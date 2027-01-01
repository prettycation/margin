#nullable enable
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;

namespace Abyss.Checkver.Sources
{
    public sealed class WingetSource
    {
        private readonly HttpFetcher _fetcher;

        public WingetSource(HttpFetcher fetcher)
        {
            ArgumentNullException.ThrowIfNull(fetcher);
            _fetcher = fetcher;
        }

        public async Task<SourceResult> FetchAsync(JObject config, CancellationToken cancellationToken = default)
        {
            ArgumentNullException.ThrowIfNull(config);
            foreach (var property in config.Properties)
            {
                if (!AllowedField(property.Key)) throw new CheckverException($"Unsupported winget source field '{property.Key}'.");
            }
            var id = config.GetStringOrNull("id");
            if (string.IsNullOrWhiteSpace(id)) throw new CheckverException("source.id is required for winget source.");
            id = id!.Trim();
            var ext = config.GetStringOrNull("ext");
            if (!string.IsNullOrWhiteSpace(ext)) ext = ext!.Trim().TrimStart('.').ToLowerInvariant();
            var requestedLocale = config.GetStringOrNull("locale");
            if (!string.IsNullOrWhiteSpace(requestedLocale)) requestedLocale = requestedLocale!.Trim();
            else requestedLocale = null;
            var requestedScope = config.GetStringOrNull("scope");
            if (!string.IsNullOrWhiteSpace(requestedScope))
            {
                requestedScope = requestedScope!.Trim().ToLowerInvariant();
                if (!string.Equals(requestedScope, "machine", StringComparison.Ordinal) &&
                    !string.Equals(requestedScope, "user", StringComparison.Ordinal))
                {
                    throw new CheckverException("source.scope must be \"machine\" or \"user\".");
                }
            }
            else
            {
                requestedScope = "machine";
            }

            var first = id.Substring(0, 1).ToLowerInvariant();
            var packagePath = id.Replace('.', '/');
            var apiOptions = GithubOptions();
            var dirUrl = $"https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/{first}/{packagePath}";
            var dirNode = JsonParser.Parse(await _fetcher.GetStringAsync(dirUrl, apiOptions, cancellationToken).ConfigureAwait(false));
            if (dirNode is not JArray dirArray) throw new CheckverException($"Unexpected WinGet manifest directory listing for '{id}'.");

            var versions = new List<string>();
            foreach (var dirEntry in dirArray.EnumerateObjects())
            {
                var name = dirEntry.GetStringOrNull("name");
                if (string.IsNullOrWhiteSpace(name) || !Regex.IsMatch(name!, "^[vV]?\\d")) continue;
                versions.Add(name!);
            }
            if (versions.Count == 0) throw new CheckverException($"No WinGet versions found for '{id}'.");
            var latest = versions[0];
            foreach (var version in versions.Skip(1))
            {
                if (VersionHelper.Compare(version, latest) > 0) latest = version;
            }

            var yamlUrl = $"https://raw.githubusercontent.com/microsoft/winget-pkgs/master/manifests/{first}/{packagePath}/{latest}/{id}.installer.yaml";
            var yamlText = await _fetcher.GetStringAsync(yamlUrl, new HttpFetchOptions(), cancellationToken).ConfigureAwait(false);
            var yaml = ParseInstallerYaml(yamlText);
            var packageVersion = yaml.TopLevel.TryGetValue("PackageVersion", out var pv) && !string.IsNullOrWhiteSpace(pv) ? pv : latest;
            packageVersion = VersionHelper.Normalize(packageVersion);
            var topScope = yaml.TopLevel.TryGetValue("Scope", out var s) ? s : null;
            var topLocale = yaml.TopLevel.TryGetValue("InstallerLocale", out var l) ? l : null;
            var topInstallerType = yaml.TopLevel.TryGetValue("InstallerType", out var it) ? it : null;

            var result = new SourceResult();
            var item = new SourceItem { Value = packageVersion };
            var selected = new Dictionary<string, JObject>(StringComparer.OrdinalIgnoreCase);
            var any = false;
            var anyExtMatch = false;
            var anyScopeMatch = false;
            foreach (var installer in yaml.Installers)
            {
                if (!installer.TryGetValue("InstallerUrl", out var installerUrl) || string.IsNullOrWhiteSpace(installerUrl)) continue;
                var fileName = Path.GetFileName(installerUrl.Split('?')[0].Split('#')[0]);
                var type = Path.GetExtension(fileName).TrimStart('.').ToLowerInvariant();
                if (string.IsNullOrWhiteSpace(type))
                {
                    var declaredType = installer.TryGetValue("InstallerType", out var itemType) && !string.IsNullOrWhiteSpace(itemType)
                        ? itemType
                        : topInstallerType;
                    type = MapInstallerType(declaredType);
                }
                if (!string.IsNullOrWhiteSpace(ext) && !string.Equals(type, ext, StringComparison.OrdinalIgnoreCase)) continue;
                anyExtMatch = true;

                if (!installer.TryGetValue("Architecture", out var arch) || string.IsNullOrWhiteSpace(arch)) continue;
                arch = arch.Trim().ToLowerInvariant();
                var scope = (installer.TryGetValue("Scope", out var sc) && !string.IsNullOrWhiteSpace(sc) ? sc : topScope) ?? "machine";
                scope = scope.Trim().ToLowerInvariant();
                if (scope != "machine" && scope != "user") scope = "machine";
                if (!string.Equals(scope, requestedScope, StringComparison.Ordinal)) continue;
                anyScopeMatch = true;
                var locale = (installer.TryGetValue("InstallerLocale", out var loc) && !string.IsNullOrWhiteSpace(loc) ? loc : topLocale)?.Trim();
                if (string.IsNullOrWhiteSpace(locale)) locale = null;
                if (requestedLocale != null)
                {
                    var wantsDefault = requestedLocale.Equals("default", StringComparison.OrdinalIgnoreCase);
                    if (wantsDefault ? locale != null : !string.Equals(locale, requestedLocale, StringComparison.OrdinalIgnoreCase)) continue;
                }
                var hash = (installer.TryGetValue("InstallerSha256", out var sha) && !string.IsNullOrWhiteSpace(sha) ? sha.Trim().ToLowerInvariant() : null);
                if (string.IsNullOrWhiteSpace(hash)) hash = null;

                any = true;
                var entry = new JObject();
                entry["architecture"] = new JString(arch);
                entry["scope"] = new JString(scope);
                entry["locale"] = locale == null ? JNull.Instance : new JString(locale);
                entry["type"] = new JString(type);
                entry["url"] = new JString(installerUrl);
                entry["sha256"] = hash == null ? JNull.Instance : new JString(hash);

                var key = arch + "." + scope;
                if (selected.TryGetValue(key, out var existing))
                {
                    var existingLocale = existing.GetStringOrNull("locale");
                    var existingIsDefault = string.IsNullOrWhiteSpace(existingLocale);
                    var entryIsDefault = locale == null;
                    if (entryIsDefault && !existingIsDefault)
                    {
                        selected[key] = entry;
                    }
                    else if (!entryIsDefault && !existingIsDefault)
                    {
                        var sameTarget = string.Equals(existing.GetString("url"), installerUrl, StringComparison.Ordinal) &&
                                         string.Equals(existing.GetStringOrNull("sha256"), hash, StringComparison.Ordinal);
                        if (!sameTarget)
                        {
                            var firstLocale = existingLocale ?? "default";
                            var secondLocale = locale ?? "default";
                            throw new CheckverException($"WinGet installer for '{id}' has ambiguous '{key}' entries ({firstLocale} / {secondLocale}). Set checkver.source.locale to \"{firstLocale}\" or \"{secondLocale}\" (use \"default\" for a non-localized installer).");
                        }
                    }
                    else if (entryIsDefault && existingIsDefault)
                    {
                        var sameHash = string.Equals(existing.GetStringOrNull("sha256"), hash, StringComparison.Ordinal);
                        if (sameHash)
                        {
                            selected[key] = entry;
                        }
                        else
                        {
                            throw new CheckverException($"WinGet installer for '{id}' has duplicate '{key}' entries (default / default).");
                        }
                    }
                }
                else
                {
                    selected[key] = entry;
                }
            }
            if (!any)
            {
                if (anyExtMatch && !anyScopeMatch)
                {
                    throw new CheckverException($"No installer matches scope '{requestedScope}' in WinGet package '{id}'.");
                }
                if (anyExtMatch && requestedLocale != null)
                {
                    throw new CheckverException($"No installer matches locale '{requestedLocale}' in WinGet package '{id}'.");
                }
                throw new CheckverException(ext == null
                    ? $"No matching installer found in WinGet package '{id}'."
                    : $"No installer matches ext '{ext}' in WinGet package '{id}'.");
            }

            var selectedInstallers = new JArray();
            foreach (var pair in selected)
            {
                selectedInstallers.Add(pair.Value);
            }

            var data = new JObject();
            data["id"] = new JString(id);
            data["version"] = new JString(packageVersion);
            data["installers"] = selectedInstallers;
            item.Data = data;
            item.Variables["winget.id"] = id;
            result.Items.Add(item);
            return result;
        }

        private static HttpFetchOptions GithubOptions()
        {
            var options = new HttpFetchOptions { HostKey = "github", Cache = true };
            options.Headers["Accept"] = "application/vnd.github+json";
            options.Headers["X-GitHub-Api-Version"] = "2022-11-28";
            var token = TokenStore.GetToken("github");
            if (!string.IsNullOrWhiteSpace(token)) options.Headers["Authorization"] = "Bearer " + token;
            return options;
        }

        private static bool AllowedField(string key)
        {
            return string.Equals(key, "type", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(key, "id", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(key, "ext", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(key, "locale", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(key, "scope", StringComparison.OrdinalIgnoreCase);
        }

        private static string MapInstallerType(string? value)
        {
            if (string.IsNullOrWhiteSpace(value)) return string.Empty;
            switch (value!.Trim().ToLowerInvariant())
            {
                case "exe":
                case "nullsoft":
                case "inno":
                case "wix":
                case "burn":
                case "portable":
                    return "exe";
                case "msi":
                    return "msi";
                case "msix":
                    return "msix";
                case "msixbundle":
                    return "msixbundle";
                case "appx":
                    return "appx";
                case "zip":
                    return "zip";
                case "7z":
                    return "7z";
                default:
                    return string.Empty;
            }
        }

        private static ParsedInstallerYaml ParseInstallerYaml(string text)
        {
            var result = new ParsedInstallerYaml();
            var inInstallers = false;
            var installersIndent = -1;
            var itemIndent = -1;
            Dictionary<string, string>? current = null;
            foreach (var rawLine in text.Replace("\r\n", "\n").Split('\n'))
            {
                if (string.IsNullOrWhiteSpace(rawLine)) continue;
                var trimmed = rawLine.Trim();
                if (trimmed.StartsWith("#", StringComparison.Ordinal)) continue;
                var leadingSpaces = rawLine.Length - rawLine.TrimStart(' ').Length;
                if (!inInstallers && leadingSpaces == 0)
                {
                    var pair = SplitKeyValue(trimmed);
                    if (pair.Key.Equals("Installers", StringComparison.OrdinalIgnoreCase))
                    {
                        inInstallers = true;
                        installersIndent = leadingSpaces;
                        itemIndent = -1;
                        current = null;
                        continue;
                    }
                    if (!string.IsNullOrEmpty(pair.Value)) result.TopLevel[pair.Key] = pair.Value!;
                    continue;
                }
                if (!inInstallers) continue;
                if (itemIndent >= 0 && leadingSpaces <= installersIndent && !trimmed.StartsWith("-", StringComparison.Ordinal))
                {
                    inInstallers = false;
                    current = null;
                    continue;
                }
                if (trimmed.StartsWith("-", StringComparison.Ordinal))
                {
                    if (itemIndent < 0) itemIndent = leadingSpaces;
                    if (leadingSpaces != itemIndent) continue;
                    current = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    result.Installers.Add(current);
                    var rest = trimmed.Substring(1).Trim();
                    if (rest.Length > 0)
                    {
                        var pair = SplitKeyValue(rest);
                        if (!string.IsNullOrEmpty(pair.Value)) current[pair.Key] = pair.Value!;
                    }
                    continue;
                }
                if (current != null && leadingSpaces > itemIndent)
                {
                    var pair = SplitKeyValue(trimmed);
                    if (!string.IsNullOrEmpty(pair.Value)) current[pair.Key] = pair.Value!;
                }
            }
            return result;
        }

        private static KeyValuePair<string, string?> SplitKeyValue(string text)
        {
            var colon = text.IndexOf(':');
            if (colon <= 0) return new KeyValuePair<string, string?>(text, null);
            var key = text.Substring(0, colon).Trim();
            var value = text.Substring(colon + 1).Trim();
            if (value.Length >= 2 && ((value[0] == '"' && value[^1] == '"') || (value[0] == '\'' && value[^1] == '\'')))
            {
                value = value.Substring(1, value.Length - 2);
            }
            return new KeyValuePair<string, string?>(key, value);
        }

        private sealed class ParsedInstallerYaml
        {
            public Dictionary<string, string> TopLevel { get; } = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            public List<Dictionary<string, string>> Installers { get; } = new List<Dictionary<string, string>>();
        }
    }
}
