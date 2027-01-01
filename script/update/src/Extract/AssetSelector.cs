#nullable enable
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;

namespace Abyss.Checkver.Extract
{
    public static class AssetSelector
    {
        private static readonly HashSet<string> ReservedCaptureNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "url", "name", "hash" };

        public static void Apply(JObject? assetsConfig, Candidate candidate, CheckResult result)
        {
            if (assetsConfig == null) return;
            if (candidate.Item?.Data is not JObject data) throw new CheckverException("assets requires selected candidate data (structured source).");
            if (data["assets"] is not JArray assets) throw new CheckverException("assets requires a selected source that exposes data.assets[].");

            foreach (var property in assetsConfig.Properties)
            {
                var id = property.Key;
                if (!Regex.IsMatch(id, "^[A-Za-z_][A-Za-z0-9_]*$", RegexOptions.CultureInvariant))
                {
                    throw new CheckverException($"Invalid assets selector name '{id}'.");
                }

                var (namePattern, urlPattern) = ParseSelector(id, property.Value);
                var nameRegex = namePattern == null ? null : CompileRegex(namePattern, $"assets.{id}.name");
                var urlRegex = urlPattern == null ? null : CompileRegex(urlPattern, $"assets.{id}.url");

                var matches = new List<(JObject Asset, Match? NameMatch, Match? UrlMatch)>();
                foreach (var asset in assets.EnumerateObjects())
                {
                    var name = asset.GetStringOrNull("name") ?? string.Empty;
                    var url = asset.GetStringOrNull("url") ?? string.Empty;
                    var nameMatch = nameRegex?.Match(name);
                    var urlMatch = urlRegex?.Match(url);
                    if (nameRegex != null && (nameMatch == null || !nameMatch.Success)) continue;
                    if (urlRegex != null && (urlMatch == null || !urlMatch.Success)) continue;
                    matches.Add((asset, nameMatch, urlMatch));
                }

                if (matches.Count == 0)
                {
                    result.MissingAssets.Add(id);
                    continue;
                }
                if (matches.Count > 1)
                {
                    var names = string.Join(", ", matches.Select(match => match.Asset.GetStringOrNull("name") ?? "<unnamed>"));
                    throw new CheckverException($"Asset selector 'assets.{id}' matched multiple assets: {names}.");
                }

                var selected = matches[0];
                var selectedName = selected.Asset.GetStringOrNull("name") ?? string.Empty;
                var selectedUrl = selected.Asset.GetStringOrNull("url") ?? string.Empty;
                result.Variables[$"assets.{id}.url"] = selectedUrl;
                result.Variables[$"assets.{id}.name"] = selectedName;
                var digest = selected.Asset.GetStringOrNull("digest");
                if (!string.IsNullOrWhiteSpace(digest))
                {
                    result.Variables[$"assets.{id}.hash"] = NormalizeDigest(digest!);
                }

                AddCaptures(result, id, nameRegex, selected.NameMatch, $"assets.{id}");
                AddCaptures(result, id, urlRegex, selected.UrlMatch, $"assets.{id}");
            }
        }

        private static (string? NamePattern, string? UrlPattern) ParseSelector(string id, JNode? node)
        {
            if (node is JString text)
            {
                if (string.IsNullOrWhiteSpace(text.Value)) throw new CheckverException($"assets.{id} selector must not be empty.");
                return (text.Value, null);
            }
            if (node is JObject obj)
            {
                foreach (var property in obj.Properties)
                {
                    if (!string.Equals(property.Key, "name", StringComparison.OrdinalIgnoreCase) &&
                        !string.Equals(property.Key, "url", StringComparison.OrdinalIgnoreCase))
                    {
                        throw new CheckverException($"Unsupported assets.{id} selector field '{property.Key}'.");
                    }
                }
                var name = obj.GetStringOrNull("name");
                var url = obj.GetStringOrNull("url");
                if (string.IsNullOrWhiteSpace(name) && string.IsNullOrWhiteSpace(url))
                {
                    throw new CheckverException($"assets.{id} selector requires name or url pattern.");
                }
                return (string.IsNullOrWhiteSpace(name) ? null : name, string.IsNullOrWhiteSpace(url) ? null : url);
            }
            throw new CheckverException($"assets.{id} selector must be a regex string or {{ name, url }} object.");
        }

        private static void AddCaptures(CheckResult result, string id, Regex? regex, Match? match, string prefix)
        {
            if (regex == null || match == null) return;
            foreach (var groupName in regex.GetGroupNames())
            {
                if (int.TryParse(groupName, out _)) continue;
                if (ReservedCaptureNames.Contains(groupName))
                {
                    throw new CheckverException($"Asset selector 'assets.{id}' capture name '{groupName}' conflicts with a reserved asset property.");
                }
                result.Variables[$"{prefix}.{groupName}"] = match.Groups[groupName].Value;
            }
        }

        private static Regex CompileRegex(string pattern, string context)
        {
            try { return new Regex(pattern, RegexOptions.CultureInvariant, TimeSpan.FromSeconds(5)); }
            catch (ArgumentException exception) { throw new CheckverException($"Invalid {context} selector regex: {exception.Message}", exception); }
        }

        private static string NormalizeDigest(string digest)
        {
            var value = digest.Trim();
            if (value.StartsWith("sha256:", StringComparison.OrdinalIgnoreCase))
            {
                value = value.Substring(7);
            }
            return value.ToLowerInvariant();
        }
    }
}
