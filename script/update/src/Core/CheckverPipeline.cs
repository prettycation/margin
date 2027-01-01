#nullable enable
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Extract;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;
using Abyss.Checkver.Sources;
using Abyss.Checkver.Sources.Git;

namespace Abyss.Checkver.Core
{
    public sealed class CheckverPipeline
    {
        private static readonly HashSet<string> AllowedCheckverFields = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "source", "extract", "select", "assets", "variables"
        };

        private readonly HttpFetcher _fetcher;
        private readonly ScriptRunner? _scriptRunner;

        public CheckverPipeline(HttpFetcher fetcher, ScriptRunner? scriptRunner = null)
        {
            ArgumentNullException.ThrowIfNull(fetcher);
            _fetcher = fetcher;
            _scriptRunner = scriptRunner;
        }

        public async Task<CheckOutcome> ResolveAsync(JObject checkver, JObject? manifest = null, CancellationToken cancellationToken = default)
        {
            ArgumentNullException.ThrowIfNull(checkver);
            foreach (var property in checkver.Properties)
            {
                if (!AllowedCheckverFields.Contains(property.Key))
                {
                    throw new CheckverException($"Unsupported checkver field '{property.Key}'.");
                }
            }

            if (checkver["source"] is not JObject sourceConfig)
            {
                throw new CheckverException("checkver.source is required and must be an object.");
            }
            var sourceType = sourceConfig.GetStringOrNull("type");
            if (string.IsNullOrWhiteSpace(sourceType)) throw new CheckverException("checkver.source.type is required.");
            sourceType = sourceType!.Trim().ToLowerInvariant();

            SourceResult sourceResult;
            switch (sourceType)
            {
                case "git":
                    var gitSource = GitSource.Create(sourceConfig, _fetcher);
                    sourceResult = await gitSource.FetchAsync(sourceConfig, cancellationToken).ConfigureAwait(false);
                    break;
                case "http":
                    var httpSource = new HttpSource(_fetcher);
                    sourceResult = await httpSource.FetchAsync(sourceConfig, cancellationToken).ConfigureAwait(false);
                    break;
                case "script":
                    sourceResult = await ScriptSource.FetchAsync(sourceConfig, _scriptRunner, cancellationToken).ConfigureAwait(false);
                    break;
                case "psgallery":
                    sourceResult = await new PsGallerySource(_fetcher).FetchAsync(sourceConfig, manifest, cancellationToken).ConfigureAwait(false);
                    break;
                case "installer":
                    sourceResult = await new InstallerSource(_fetcher).FetchAsync(sourceConfig, cancellationToken).ConfigureAwait(false);
                    break;
                case "winget":
                    sourceResult = await new WingetSource(_fetcher).FetchAsync(sourceConfig, cancellationToken).ConfigureAwait(false);
                    break;
                default:
                    throw new CheckverException($"Source type '{sourceType}' is not implemented yet.");
            }

            var extractConfig = ExtractConfig.Parse(RequireObject(checkver, "extract"));
            var selectConfig = SelectConfig.Parse(RequireObject(checkver, "select"));
            var assetsConfig = RequireObject(checkver, "assets");
            var variablesConfig = RequireObject(checkver, "variables");

            var candidates = new List<Candidate>();
            foreach (var item in sourceResult.Items)
            {
                candidates.AddRange(Extractor.Extract(item, extractConfig));
            }
            if (candidates.Count == 0)
            {
                throw new CheckverException($"extract did not produce any version candidate from source '{sourceType}'.");
            }

            var isDocumentSource = sourceResult.Items.Count > 0 && sourceResult.Items[0].Kind == SourceItemKind.Document;
            var selection = CandidateSelector.Select(candidates, selectConfig, isDocumentSource);
            if (selection.Candidate == null)
            {
                if (selection.FilteredByMax)
                {
                    return new CheckOutcome
                    {
                        Result = null,
                        FilteredByMax = true,
                        Warning = $"No version <= max '{selectConfig.Max}'."
                    };
                }
                throw new CheckverException("No version candidate was selected.");
            }

            var selected = selection.Candidate;
            if (!VersionHelper.HasValidVersionChars(selected.Version))
            {
                throw new CheckverException($"Selected version '{selected.Version}' contains unsupported characters. Versions may only contain letters, digits, '_', '.', '+' and '-'.");
            }
            var isDefaultExtract = extractConfig == null ||
                (string.IsNullOrWhiteSpace(extractConfig.JsonPath) &&
                 string.IsNullOrWhiteSpace(extractConfig.XPath) &&
                 string.IsNullOrWhiteSpace(extractConfig.Regex));
            if (isDefaultExtract && !VersionHelper.IsVersionLike(selected.Version))
            {
                throw new CheckverException($"Default extraction produced non-version value '{selected.Version}' from source '{sourceType}'. Configure checkver.extract.regex or extract.replace to extract a numeric version.");
            }
            var checkResult = new CheckResult
            {
                Version = selected.Version,
                SourceType = sourceType,
                SourceResult = sourceResult,
                SelectedData = selected.Item?.Data as JObject
            };
            foreach (var pair in VersionHelper.CreateVersionViews(selected.Version))
            {
                checkResult.Variables[pair.Key] = pair.Value;
            }
            foreach (var pair in selected.Variables)
            {
                checkResult.Variables[pair.Key] = pair.Value;
            }
            if (string.Equals(sourceType, "psgallery", StringComparison.Ordinal) &&
                checkResult.Variables.TryGetValue("psgallery.name", out var psGalleryName))
            {
                checkResult.Variables["psgallery.version"] = selected.Version;
                checkResult.Variables["psgallery.url"] = PsGallerySource.BuildPackageUrl(psGalleryName, selected.Version);
            }

            if (assetsConfig != null)
            {
                AssetSelector.Apply(assetsConfig, selected, checkResult);
            }

            var resolvedVariables = VariableResolver.Resolve(variablesConfig, selected, checkResult.Variables);
            checkResult.Variables.Clear();
            foreach (var pair in resolvedVariables) checkResult.Variables[pair.Key] = pair.Value;

            return new CheckOutcome { Result = checkResult };
        }

        private static JObject? RequireObject(JObject parent, string key)
        {
            if (!parent.ContainsKey(key)) return null;
            var node = parent[key];
            if (node.IsNullOrJsonNull()) return null;
            if (node is not JObject obj) throw new CheckverException($"checkver.{key} must be an object.");
            return obj;
        }
    }
}
