#nullable enable
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;

namespace Abyss.Checkver.Update
{
    public sealed class AutoUpdateOutcome
    {
        public JObject Manifest { get; init; } = new JObject();
        public List<string> Warnings { get; } = new List<string>();
        public bool Changed { get; set; }
    }

    public sealed class AutoUpdateEngine
    {
        private static readonly HashSet<string> ReservedTopLevel = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "version", "hash", "checkver", "autoupdate"
        };

        private static readonly Regex VersionPlaceholderRegex = new Regex(
            @"\{\{[ \t]*version[ \t]*\}\}",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        private static readonly Regex VersionPrefixRegex = new Regex(
            @"(?<![A-Za-z0-9_])[vV](?=\{\{[ \t]*version[ \t]*\}\})",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        private static readonly Regex VersionZeroSuffixRegex = new Regex(
            @"(\{\{[ \t]*version[ \t]*\}\})\.0(?![0-9])(?!\.[0-9])",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        private readonly HashResolver _hashResolver;

        public AutoUpdateEngine(HttpFetcher fetcher)
        {
            ArgumentNullException.ThrowIfNull(fetcher);
            _hashResolver = new HashResolver(fetcher);
        }

        public async Task<AutoUpdateOutcome> ApplyAsync(JObject manifest, JObject autoupdate, CheckResult result, CancellationToken cancellationToken = default)
        {
            ArgumentNullException.ThrowIfNull(manifest);
            ArgumentNullException.ThrowIfNull(autoupdate);
            ArgumentNullException.ThrowIfNull(result);

            foreach (var property in autoupdate.Properties)
            {
                if (ReservedTopLevel.Contains(property.Key))
                {
                    throw new CheckverException($"autoupdate field '{property.Key}' is reserved and cannot be used.");
                }
                if (string.Equals(property.Key, "hash", StringComparison.OrdinalIgnoreCase))
                {
                    throw new CheckverException("autoupdate.hashes are automatic; the hash field is not allowed.");
                }
            }

            var updated = (JObject)manifest.DeepClone();
            var outcome = new AutoUpdateOutcome { Manifest = updated };
            var hasTopLevelPatch = false;
            var topPatch = new JObject();
            foreach (var property in autoupdate.Properties)
            {
                if (string.Equals(property.Key, "architecture", StringComparison.OrdinalIgnoreCase))
                {
                    if (property.Key != "architecture") throw new CheckverException("autoupdate.architecture must use the canonical lowercase key.");
                    continue;
                }
                hasTopLevelPatch = true;
                if (property.Value is JObject patchObj && ContainsReservedProperty(patchObj))
                {
                    throw new CheckverException($"autoupdate.{property.Key} contains a reserved field.");
                }
                topPatch[property.Key] = property.Value?.DeepClone() ?? JNull.Instance;
            }

            List<string>? topLevelHashes = null;
            if (hasTopLevelPatch)
            {
                var topLevelVariables = GetRenderVariables(result, null, updated);
                var renderedTopPatch = RenderNode(topPatch, topLevelVariables, result, null) as JObject ?? new JObject();
                NormalizeRenderedUrls(renderedTopPatch, updated);
                if (renderedTopPatch["url"] != null)
                {
                    var resolvedTopUrl = await ResolveUrlNodeAsync(
                        renderedTopPatch["url"]!,
                        topPatch["url"],
                        topLevelVariables,
                        result,
                        updated,
                        cancellationToken).ConfigureAwait(false);
                    renderedTopPatch["url"] = resolvedTopUrl.UrlNode;
                    topLevelHashes = resolvedTopUrl.Hashes;
                }
                ApplyObjectPatch(updated, renderedTopPatch, "autoupdate");
            }

            var hasArchitecturePatch = autoupdate.Properties.Any(p => string.Equals(p.Key, "architecture", StringComparison.OrdinalIgnoreCase));
            var manifestHasArchitecture = updated["architecture"] is JObject;

            if (hasArchitecturePatch || manifestHasArchitecture)
            {
                if (!manifestHasArchitecture && hasArchitecturePatch)
                {
                    throw new CheckverException("autoupdate.architecture cannot be applied to a manifest without architecture.");
                }
                if (manifestHasArchitecture && !hasArchitecturePatch)
                {
                    throw new CheckverException("Manifest uses architecture but autoupdate.architecture is missing.");
                }
                if (hasArchitecturePatch && updated["architecture"] is JObject manifestArch)
                {
                    if (autoupdate["architecture"] is not JObject autoArch)
                    {
                        throw new CheckverException("autoupdate.architecture must be an object.");
                    }
                    await ApplyArchitectureAsync(outcome, manifestArch, autoArch, result, cancellationToken).ConfigureAwait(false);
                }
            }

            if (updated["url"] != null)
            {
                if (topLevelHashes != null)
                {
                    SetHashNode(updated, topLevelHashes, updated["url"]!);
                }
                else
                {
                    var resolvedUrl = await ResolveUrlNodeAsync(
                        updated["url"]!,
                        null,
                        GetRenderVariables(result, null, updated),
                        result,
                        updated,
                        cancellationToken).ConfigureAwait(false);
                    updated["url"] = resolvedUrl.UrlNode;
                    SetHashNode(updated, resolvedUrl.Hashes, resolvedUrl.UrlNode);
                }
            }

            updated["version"] = new JString(result.Version);
            outcome.Changed = true;
            return outcome;
        }

        public async Task<AutoUpdateOutcome> RecoverPendingAsync(JObject manifest, JObject autoupdate, CheckResult result, CancellationToken cancellationToken = default)
        {
            ArgumentNullException.ThrowIfNull(manifest);
            ArgumentNullException.ThrowIfNull(autoupdate);
            ArgumentNullException.ThrowIfNull(result);

            var updated = (JObject)manifest.DeepClone();
            var outcome = new AutoUpdateOutcome { Manifest = updated };
            if (updated["architecture"] is not JObject manifestArch) return outcome;
            if (autoupdate["architecture"] is not JObject autoArch) return outcome;
            if (!ManifestPlaceholders.HasActiveArchitecture(manifestArch)) return outcome;

            foreach (var property in manifestArch.Properties)
            {
                if (property.Value is not JObject target) continue;
                if (!ManifestPlaceholders.IsPlaceholderPair(target["url"], target["hash"])) continue;
                var name = property.Key;
                if (autoArch[name] is not JObject patch) continue;
                if (ContainsReservedProperty(patch)) throw new CheckverException($"autoupdate.architecture.{name} contains a reserved field.");
                try
                {
                    var variables = GetRenderVariables(result, name, updated);
                    var rendered = RenderNode(patch, variables, result, name) as JObject ?? throw new CheckverException($"autoupdate.architecture.{name} must be an object.");
                    NormalizeRenderedUrls(rendered, updated);
                    if (rendered["url"] == null) throw new CheckverException($"autoupdate.architecture.{name}.url is required.");
                    if (ManifestPlaceholders.IsPlaceholderPair(rendered["url"], rendered["hash"]))
                    {
                        throw new ArchitectureUnavailableException(name, "rendered URL/hash is still a placeholder.");
                    }
                    var resolvedUrl = await ResolveUrlNodeAsync(
                        rendered["url"]!,
                        patch["url"],
                        variables,
                        result,
                        updated,
                        cancellationToken).ConfigureAwait(false);
                    rendered["url"] = resolvedUrl.UrlNode;
                    ApplyObjectPatch(target, rendered, $"autoupdate.architecture.{name}");
                    SetHashNode(target, resolvedUrl.Hashes, rendered["url"]!);
                    outcome.Warnings.Add($"{name} restored");
                    outcome.Changed = true;
                }
                catch (ArchitectureUnavailableException)
                {
                }
                catch (AssetUnavailableException)
                {
                }
            }
            return outcome;
        }

        private async Task ApplyArchitectureAsync(
            AutoUpdateOutcome outcome,
            JObject manifestArch,
            JObject autoArch,
            CheckResult result,
            CancellationToken cancellationToken)
        {
            var manifestNames = manifestArch.Properties.Select(p => p.Key).ToList();
            var autoNames = autoArch.Properties.Select(p => p.Key).ToList();
            foreach (var name in manifestNames)
            {
                if (!autoArch.ContainsKey(name)) throw new CheckverException($"autoupdate.architecture.{name} is missing for manifest architecture '{name}'.");
            }
            foreach (var name in autoNames)
            {
                if (!manifestArch.ContainsKey(name)) throw new CheckverException($"autoupdate.architecture.{name} references an architecture not present in manifest.");
            }

            var states = new List<ArchitectureState>();
            var hasActiveArchitecture = ManifestPlaceholders.HasActiveArchitecture(manifestArch);
            foreach (var name in manifestNames)
            {
                var target = manifestArch[name] as JObject ?? throw new CheckverException($"manifest.architecture.{name} must be an object.");
                var patch = autoArch[name] as JObject ?? throw new CheckverException($"autoupdate.architecture.{name} must be an object.");
                if (ContainsReservedProperty(patch)) throw new CheckverException($"autoupdate.architecture.{name} contains a reserved field.");
                var pending = hasActiveArchitecture && ManifestPlaceholders.IsPlaceholderPair(target["url"], target["hash"]);
                var state = new ArchitectureState
                {
                    Name = name,
                    Target = target,
                    Pending = pending,
                    Patch = patch
                };
                try
                {
                    var variables = GetRenderVariables(result, name, outcome.Manifest);
                    var rendered = RenderNode(patch, variables, result, name) as JObject ?? throw new CheckverException($"autoupdate.architecture.{name} must be an object.");
                    NormalizeRenderedUrls(rendered, outcome.Manifest);
                    if (rendered["url"] == null) throw new CheckverException($"autoupdate.architecture.{name}.url is required.");
                    if (ManifestPlaceholders.IsPlaceholderPair(rendered["url"], rendered["hash"]))
                    {
                        throw new ArchitectureUnavailableException(name, "rendered URL/hash is still a placeholder.");
                    }
                    var resolvedUrl = await ResolveUrlNodeAsync(
                        rendered["url"]!,
                        patch["url"],
                        variables,
                        result,
                        outcome.Manifest,
                        cancellationToken).ConfigureAwait(false);
                    rendered["url"] = resolvedUrl.UrlNode;
                    state.RenderedPatch = rendered;
                    state.Hashes = resolvedUrl.Hashes;
                    state.Available = true;
                }
                catch (ArchitectureUnavailableException exception)
                {
                    state.Available = false;
                    state.FailureReason = exception.Reason;
                }
                catch (AssetUnavailableException exception)
                {
                    state.Available = false;
                    state.FailureReason = exception.Message;
                }
                states.Add(state);
            }

            if (!states.Any(state => state.Available))
            {
                var details = string.Join("; ", states
                    .GroupBy(state => string.IsNullOrWhiteSpace(state.FailureReason) ? "asset unavailable" : state.FailureReason!, StringComparer.Ordinal)
                    .Select(group => $"{string.Join(", ", group.Select(state => state.Name))}: {group.Key}"));
                throw new AllArchitecturesUnavailableException($"All architectures are unavailable for the new version; manifest was not updated. Details: {details}");
            }

            foreach (var state in states)
            {
                if (state.Available)
                {
                    var rendered = state.RenderedPatch!;
                    ApplyObjectPatch(state.Target, rendered, $"autoupdate.architecture.{state.Name}");
                    SetHashNode(state.Target, state.Hashes!, rendered["url"]!);
                    if (state.Pending)
                    {
                        outcome.Warnings.Add($"{state.Name} restored");
                    }
                }
                else if (state.Pending)
                {
                    // Already pending and still unavailable: keep placeholders unchanged.
                }
                else
                {
                    ManifestPlaceholders.SetPlaceholders(state.Target);
                    outcome.Warnings.Add($"{state.Name} marked pending (no available asset)");
                }
            }
        }

        private async Task<ResolvedUrlNode> ResolveUrlNodeAsync(
            JNode renderedUrlNode,
            JNode? templateUrlNode,
            IReadOnlyDictionary<string, string> variables,
            CheckResult result,
            JObject manifest,
            CancellationToken cancellationToken)
        {
            if (renderedUrlNode is JString text)
            {
                if (string.IsNullOrWhiteSpace(text.Value)) throw new CheckverException("URL template must not be empty.");
                var template = (templateUrlNode as JString)?.Value;
                var resolved = await ResolveSingleUrlAsync(text.Value, template, variables, result, manifest, cancellationToken).ConfigureAwait(false);
                var node = new ResolvedUrlNode { UrlNode = new JString(resolved.Url) };
                node.Hashes.Add(resolved.Hash);
                return node;
            }
            if (renderedUrlNode is JArray array)
            {
                var resolvedArray = new JArray();
                var resultNode = new ResolvedUrlNode();
                var templateItems = (templateUrlNode as JArray)?.Items;
                for (var i = 0; i < array.Items.Count; i++)
                {
                    if (array.Items[i] is not JString urlText || string.IsNullOrWhiteSpace(urlText.Value))
                    {
                        throw new CheckverException("URL array items must be non-empty strings.");
                    }
                    var template = templateItems != null && i < templateItems.Count && templateItems[i] is JString templateText
                        ? templateText.Value
                        : null;
                    var resolved = await ResolveSingleUrlAsync(urlText.Value, template, variables, result, manifest, cancellationToken).ConfigureAwait(false);
                    resolvedArray.Add(new JString(resolved.Url));
                    resultNode.Hashes.Add(resolved.Hash);
                }
                resultNode.UrlNode = resolvedArray;
                return resultNode;
            }
            throw new CheckverException("URL must be a string or an array of strings.");
        }

        private async Task<(string Url, string Hash)> ResolveSingleUrlAsync(
            string renderedUrl,
            string? templateUrl,
            IReadOnlyDictionary<string, string> variables,
            CheckResult result,
            JObject manifest,
            CancellationToken cancellationToken)
        {
            var candidates = new List<string>();
            AddUrlCandidate(candidates, renderedUrl);
            if (!string.IsNullOrWhiteSpace(templateUrl))
            {
                foreach (var template in GetUrlTemplateVariants(templateUrl!))
                {
                    string candidate;
                    try
                    {
                        candidate = TemplateEngine.Render(template, variables);
                    }
                    catch (TemplateRenderException exception)
                    {
                        throw new CheckverException($"Template rendering failed: {exception.Message}", exception);
                    }
                    AddUrlCandidate(candidates, NormalizeRenderedUrl(candidate, manifest));
                }
            }

            AssetUnavailableException? firstUnavailable = null;
            foreach (var candidate in candidates)
            {
                try
                {
                    var hash = await _hashResolver.ResolveAsync(candidate, result, cancellationToken).ConfigureAwait(false);
                    return (candidate, hash);
                }
                catch (AssetUnavailableException exception)
                {
                    if (firstUnavailable == null) firstUnavailable = exception;
                }
            }
            if (firstUnavailable != null) throw firstUnavailable;
            throw new CheckverException("URL resolution failed.");
        }

        private static IEnumerable<string> GetUrlTemplateVariants(string template)
        {
            if (!VersionPlaceholderRegex.IsMatch(template)) yield break;

            var prefixVariant = ToggleVersionPrefix(template);
            var zeroSuffixVariant = ToggleVersionZeroSuffix(template);
            if (prefixVariant != null) yield return prefixVariant;
            if (zeroSuffixVariant != null) yield return zeroSuffixVariant;
            if (prefixVariant != null && zeroSuffixVariant != null)
            {
                var bothVariant = ToggleVersionZeroSuffix(prefixVariant) ?? ToggleVersionPrefix(zeroSuffixVariant);
                if (bothVariant != null) yield return bothVariant;
            }
        }

        private static string? ToggleVersionPrefix(string template)
        {
            var withoutPrefix = VersionPrefixRegex.Replace(template, string.Empty);
            if (!string.Equals(withoutPrefix, template, StringComparison.Ordinal)) return withoutPrefix;

            var withPrefix = VersionPlaceholderRegex.Replace(template, match => "v" + match.Value);
            return string.Equals(withPrefix, template, StringComparison.Ordinal) ? null : withPrefix;
        }

        private static string? ToggleVersionZeroSuffix(string template)
        {
            var withoutSuffix = VersionZeroSuffixRegex.Replace(template, match => match.Groups[1].Value);
            if (!string.Equals(withoutSuffix, template, StringComparison.Ordinal)) return withoutSuffix;

            var withSuffix = VersionPlaceholderRegex.Replace(template, match => match.Value + ".0");
            return string.Equals(withSuffix, template, StringComparison.Ordinal) ? null : withSuffix;
        }

        private static void AddUrlCandidate(List<string> candidates, string candidate)
        {
            if (string.IsNullOrWhiteSpace(candidate)) return;
            foreach (var existing in candidates)
            {
                if (string.Equals(existing, candidate, StringComparison.Ordinal))
                {
                    return;
                }
            }
            candidates.Add(candidate);
        }

        private static void SetHashNode(JObject target, List<string> hashes, JNode urlNode)
        {
            if (urlNode is JArray)
            {
                var array = new JArray();
                foreach (var hash in hashes) array.Add(new JString(hash));
                target["hash"] = array;
            }
            else
            {
                if (hashes.Count != 1) throw new CheckverException("Single URL must produce exactly one hash.");
                target["hash"] = new JString(hashes[0]);
            }
        }

        private static IReadOnlyDictionary<string, string> GetRenderVariables(CheckResult result, string? architectureName, JObject manifest)
        {
            if (!string.Equals(result.SourceType, "winget", StringComparison.OrdinalIgnoreCase))
            {
                return result.Variables;
            }
            var wingetUrl = ResolveWingetUrl(result, architectureName ?? "64bit");
            if (wingetUrl == null)
            {
                return result.Variables;
            }
            var variables = new Dictionary<string, string>(result.Variables, StringComparer.Ordinal)
            {
                ["winget.url"] = wingetUrl
            };
            return variables;
        }

        private static string? ResolveWingetUrl(CheckResult result, string architectureName)
        {
            if (result.SelectedData == null || result.SelectedData["installers"] is not JArray installers)
            {
                return null;
            }
            var candidates = architectureName switch
            {
                "64bit" => new[] { "x64", "x86", "neutral" },
                "arm64" => new[] { "arm64", "neutral" },
                _ => new[] { architectureName }
            };
            foreach (var candidate in candidates)
            {
                foreach (var installer in installers.EnumerateObjects())
                {
                    var arch = installer.GetStringOrNull("architecture");
                    if (!string.Equals(arch, candidate, StringComparison.OrdinalIgnoreCase)) continue;
                    var url = installer.GetStringOrNull("url");
                    if (!string.IsNullOrWhiteSpace(url))
                    {
                        return url;
                    }
                }
            }
            return null;
        }

        private static void NormalizeRenderedUrls(JObject patch, JObject manifest)
        {
            if (!patch.ContainsKey("url")) return;
            if (patch["url"] is JString urlText)
            {
                patch["url"] = new JString(NormalizeRenderedUrl(urlText.Value, manifest));
                return;
            }
            if (patch["url"] is JArray urlArray)
            {
                var normalized = new JArray();
                foreach (var item in urlArray.Items)
                {
                    if (item is JString itemText)
                    {
                        normalized.Add(new JString(NormalizeRenderedUrl(itemText.Value, manifest)));
                    }
                    else
                    {
                        normalized.Add(item?.DeepClone() ?? JNull.Instance);
                    }
                }
                patch["url"] = normalized;
            }
        }

        private static string NormalizeRenderedUrl(string url, JObject manifest)
        {
            if (string.IsNullOrWhiteSpace(url)) return url;
            if (url.Contains("#/", StringComparison.Ordinal)) return url;
            var bareFragment = url.IndexOf('#');
            if (bareFragment >= 0) url = url.Substring(0, bareFragment);
            var method = GetInstallMethod(manifest);
            if (string.Equals(method, "msi", StringComparison.Ordinal))
            {
                var extension = GetUrlFileNameExtension(url);
                if (extension.Length == 0 || string.Equals(extension, ".msi", StringComparison.OrdinalIgnoreCase))
                {
                    return url + "#/dl.msi_";
                }
                return url;
            }
            if (string.Equals(method, "app", StringComparison.Ordinal) ||
                string.Equals(method, "inno", StringComparison.Ordinal) ||
                string.Equals(method, "burn", StringComparison.Ordinal))
            {
                var extension = GetUrlFileNameExtension(url);
                if (string.Equals(extension, ".exe", StringComparison.OrdinalIgnoreCase)) return url;
                return url + "#/dl.exe";
            }
            return url;
        }

        private static string GetInstallMethod(JObject manifest)
        {
            if (manifest["abyss"] is not JObject abyss) return string.Empty;
            if (abyss["install"] is not JObject install) return string.Empty;
            var method = install.GetStringOrNull("method");
            return string.IsNullOrWhiteSpace(method) ? string.Empty : method!.Trim().ToLowerInvariant();
        }

        private static string GetUrlFileNameExtension(string url)
        {
            var end = url.Length;
            var query = url.IndexOf('?');
            if (query >= 0 && query < end) end = query;
            var fragment = url.IndexOf('#');
            if (fragment >= 0 && fragment < end) end = fragment;
            var path = end > 0 ? url.Substring(0, end) : string.Empty;
            var slash = path.LastIndexOf('/');
            var name = slash >= 0 ? path.Substring(slash + 1) : path;
            var dot = name.LastIndexOf('.');
            return dot >= 0 ? name.Substring(dot).ToLowerInvariant() : string.Empty;
        }

        private static JNode? RenderNode(JNode? node, IReadOnlyDictionary<string, string> variables, CheckResult result, string? architectureName)
        {
            switch (node)
            {
                case null:
                case JNull _:
                    return JNull.Instance;
                case JBool boolean:
                    return new JBool(boolean.Value);
                case JNumber number:
                    return new JNumber(number.RawText);
                case JString text:
                    ThrowIfMissingResource(text.Value, variables, result, architectureName);
                    try { return new JString(TemplateEngine.Render(text.Value, variables)); }
                    catch (TemplateRenderException exception)
                    {
                        throw new CheckverException($"Template rendering failed: {exception.Message}", exception);
                    }
                case JArray array:
                    var renderedArray = new JArray();
                    foreach (var item in array.Items) renderedArray.Add(RenderNode(item, variables, result, architectureName));
                    return renderedArray;
                case JObject obj:
                    var renderedObject = new JObject();
                    foreach (var property in obj.Properties)
                    {
                        renderedObject[property.Key] = RenderNode(property.Value, variables, result, architectureName);
                    }
                    return renderedObject;
                default:
                    throw new CheckverException($"Unsupported template node type '{node.GetType().Name}'.");
            }
        }

        private static void ThrowIfMissingResource(string template, IReadOnlyDictionary<string, string> variables, CheckResult result, string? architectureName)
        {
            foreach (var reference in TemplateEngine.GetReferencedVariables(template))
            {
                if (variables.ContainsKey(reference)) continue;
                if (reference.StartsWith("assets.", StringComparison.Ordinal))
                {
                    var parts = reference.Split('.');
                    if (parts.Length >= 2 && result.MissingAssets.Contains(parts[1]))
                    {
                        if (architectureName != null) throw new ArchitectureUnavailableException(architectureName, $"missing asset '{parts[1]}'");
                        throw new CheckverException($"Template references missing asset '{parts[1]}'.");
                    }
                }
                if (string.Equals(reference, "winget.url", StringComparison.Ordinal) &&
                    string.Equals(result.SourceType, "winget", StringComparison.OrdinalIgnoreCase))
                {
                    if (architectureName != null) throw new ArchitectureUnavailableException(architectureName, $"missing winget resource '{reference}'");
                    throw new CheckverException($"Template references missing WinGet resource '{reference}'.");
                }
            }
        }

        private static void ApplyObjectPatch(JObject target, JObject patch, string path)
        {
            foreach (var property in patch.Properties)
            {
                if (!target.ContainsKey(property.Key))
                {
                    throw new CheckverException($"{path}.{property.Key} does not exist in manifest.");
                }
                if (property.Value is JObject patchObject)
                {
                    if (target[property.Key] is not JObject targetObject)
                    {
                        throw new CheckverException($"{path}.{property.Key} type mismatch: object expected.");
                    }
                    ApplyObjectPatch(targetObject, patchObject, path + "." + property.Key);
                }
                else if (property.Value is JArray patchArray)
                {
                    if (target[property.Key] is not JArray)
                    {
                        throw new CheckverException($"{path}.{property.Key} type mismatch: array expected.");
                    }
                    target[property.Key] = (JArray)patchArray.DeepClone();
                }
                else
                {
                    if (target[property.Key] is JObject || target[property.Key] is JArray)
                    {
                        throw new CheckverException($"{path}.{property.Key} type mismatch: scalar expected.");
                    }
                    target[property.Key] = property.Value?.DeepClone() ?? JNull.Instance;
                }
            }
        }

        private static bool ContainsReservedProperty(JObject obj)
        {
            foreach (var property in obj.Properties)
            {
                if (ReservedTopLevel.Contains(property.Key)) return true;
                if (property.Value is JObject nested && ContainsReservedProperty(nested)) return true;
            }
            return false;
        }

        private sealed class ArchitectureState
        {
            public string Name { get; init; } = string.Empty;
            public JObject Target { get; init; } = new JObject();
            public JObject Patch { get; init; } = new JObject();
            public bool Pending { get; init; }
            public bool Available { get; set; }
            public string? FailureReason { get; set; }
            public JObject? RenderedPatch { get; set; }
            public List<string>? Hashes { get; set; }
        }

        private sealed class ResolvedUrlNode
        {
            public JNode UrlNode { get; set; } = JNull.Instance;
            public List<string> Hashes { get; } = new List<string>();
        }
    }
}
