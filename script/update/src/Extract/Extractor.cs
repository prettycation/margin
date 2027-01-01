#nullable enable
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;

namespace Abyss.Checkver.Extract
{
    public sealed class ExtractConfig
    {
        public string? JsonPath { get; init; }
        public string? XPath { get; init; }
        public string? Regex { get; init; }
        public string? Replace { get; init; }

        public static ExtractConfig? Parse(JObject? obj)
        {
            if (obj == null) return null;
            var allowed = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "jsonpath", "xpath", "regex", "replace" };
            foreach (var property in obj.Properties)
            {
                if (!allowed.Contains(property.Key)) throw new CheckverException($"Unsupported extract field '{property.Key}'.");
            }

            var jsonPath = obj.GetStringOrNull("jsonpath");
            var xpath = obj.GetStringOrNull("xpath");
            var regex = obj.GetStringOrNull("regex");
            var replace = obj.GetStringOrNull("replace");
            if (!string.IsNullOrEmpty(jsonPath) && !string.IsNullOrEmpty(xpath))
            {
                throw new CheckverException("extract.jsonpath and extract.xpath cannot be used together.");
            }
            if (!string.IsNullOrEmpty(replace) && string.IsNullOrWhiteSpace(regex))
            {
                throw new CheckverException("extract.replace requires extract.regex.");
            }
            if (jsonPath != null && string.IsNullOrWhiteSpace(jsonPath)) throw new CheckverException("extract.jsonpath must not be empty.");
            if (xpath != null && string.IsNullOrWhiteSpace(xpath)) throw new CheckverException("extract.xpath must not be empty.");
            if (regex != null && string.IsNullOrWhiteSpace(regex)) throw new CheckverException("extract.regex must not be empty.");
            if (replace != null && string.IsNullOrWhiteSpace(replace)) throw new CheckverException("extract.replace must not be empty.");

            return new ExtractConfig { JsonPath = jsonPath, XPath = xpath, Regex = regex, Replace = replace };
        }
    }

    public static class Extractor
    {
        private const string DefaultDocumentRegex = @"(?:[vV]\.?)?([\w.+\-]+\d[\w.+\-]*)";

        public static IReadOnlyList<Candidate> Extract(SourceItem item, ExtractConfig? config)
        {
            ArgumentNullException.ThrowIfNull(item);
            config ??= new ExtractConfig();

            List<string> inputs;
            var fromStructuredSelector = false;
            if (!string.IsNullOrWhiteSpace(config.JsonPath))
            {
                inputs = ExtractJsonPath(item, config.JsonPath!).ToList();
                fromStructuredSelector = true;
            }
            else if (!string.IsNullOrWhiteSpace(config.XPath))
            {
                inputs = ExtractXPath(item, config.XPath!).ToList();
                fromStructuredSelector = true;
            }
            else
            {
                inputs = new List<string> { item.Value ?? string.Empty };
            }

            var candidates = new List<Candidate>();
            if (!string.IsNullOrWhiteSpace(config.Regex))
            {
                var regex = CompileRegex(config.Regex!, "extract.regex");
                var groupNames = regex.GetGroupNames();
                foreach (var input in inputs)
                {
                    if (input == null) continue;
                    MatchCollection matches;
                    try { matches = regex.Matches(input); }
                    catch (RegexMatchTimeoutException exception) { throw new CheckverException("extract.regex timed out.", exception); }
                    foreach (Match match in matches)
                    {
                        if (!match.Success) continue;
                        string rawVersion;
                        if (!string.IsNullOrWhiteSpace(config.Replace))
                        {
                            try { rawVersion = match.Result(config.Replace!); }
                            catch (Exception exception) { throw new CheckverException($"Invalid extract.replace '{config.Replace}': {exception.Message}", exception); }
                        }
                        else if (groupNames.Contains("version") && match.Groups["version"].Success)
                        {
                            rawVersion = match.Groups["version"].Value;
                        }
                        else if (match.Groups.Count > 1)
                        {
                            rawVersion = match.Groups[1].Value;
                        }
                        else
                        {
                            rawVersion = match.Value;
                        }

                        var version = VersionHelper.Normalize(rawVersion);
                        if (string.IsNullOrWhiteSpace(version)) continue;
                        var candidate = new Candidate { Version = version, Item = item };
                        foreach (var pair in item.Variables) candidate.Variables[pair.Key] = pair.Value;
                        foreach (var groupName in groupNames)
                        {
                            if (int.TryParse(groupName, out _)) continue;
                            candidate.Variables["match." + groupName] = match.Groups[groupName].Value;
                        }
                        candidates.Add(candidate);
                    }
                }
                return candidates;
            }

            if (fromStructuredSelector)
            {
                foreach (var text in inputs)
                {
                    var version = VersionHelper.Normalize(text);
                    if (string.IsNullOrWhiteSpace(version)) continue;
                    candidates.Add(CreateCandidate(version, item));
                }
                return candidates;
            }

            if (item.Kind == SourceItemKind.Document)
            {
                var regex = CompileRegex(DefaultDocumentRegex, "default version regex");
                foreach (Match match in regex.Matches(item.Value ?? string.Empty))
                {
                    if (!match.Success) continue;
                    var raw = match.Groups.Count > 1 ? match.Groups[1].Value : match.Value;
                    var version = VersionHelper.Normalize(raw);
                    if (string.IsNullOrWhiteSpace(version)) continue;
                    candidates.Add(CreateCandidate(version, item));
                }
                return candidates;
            }

            var directVersion = VersionHelper.Normalize(item.Value);
            if (!string.IsNullOrWhiteSpace(directVersion)) candidates.Add(CreateCandidate(directVersion, item));
            return candidates;
        }

        private static Candidate CreateCandidate(string version, SourceItem item)
        {
            var candidate = new Candidate { Version = version, Item = item };
            foreach (var pair in item.Variables) candidate.Variables[pair.Key] = pair.Value;
            return candidate;
        }

        private static IEnumerable<string> ExtractJsonPath(SourceItem item, string jsonPath)
        {
            JNode data;
            if (item.Data != null)
            {
                data = item.Data;
            }
            else
            {
                try { data = JsonParser.Parse(item.Value ?? string.Empty); }
                catch (Exception exception) { throw new CheckverException($"extract.jsonpath requires JSON data: {exception.Message}", exception); }
            }
            return JsonPathEvaluator.EvaluateTextValues(data, jsonPath);
        }

        private static IEnumerable<string> ExtractXPath(SourceItem item, string xpath)
        {
            string text;
            if (item.Data is JString dataText) text = dataText.Value;
            else if (item.Data == null) text = item.Value ?? string.Empty;
            else throw new CheckverException("extract.xpath requires XML text input.");
            return XPathEvaluator.EvaluateTextValues(text, xpath);
        }

        private static Regex CompileRegex(string pattern, string context)
        {
            try { return new Regex(pattern, RegexOptions.CultureInvariant, TimeSpan.FromSeconds(10)); }
            catch (ArgumentException exception) { throw new CheckverException($"Invalid {context}: {exception.Message}", exception); }
        }
    }
}
