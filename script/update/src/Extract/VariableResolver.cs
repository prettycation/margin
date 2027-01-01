#nullable enable
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;

namespace Abyss.Checkver.Extract
{
    public static class VariableResolver
    {
        private static readonly HashSet<string> ReservedNames = new HashSet<string>(StringComparer.Ordinal)
        {
            "version", "match", "git", "winget", "psgallery", "http", "installer", "script", "artifact", "assets"
        };

        public static Dictionary<string, string> Resolve(JObject? variablesConfig, Candidate candidate, IReadOnlyDictionary<string, string> baseVariables)
        {
            var all = new Dictionary<string, string>(baseVariables, StringComparer.Ordinal);
            if (variablesConfig == null) return all;

            var definitions = new Dictionary<string, JNode?>(StringComparer.Ordinal);
            foreach (var property in variablesConfig.Properties)
            {
                var name = property.Key;
                if (!Regex.IsMatch(name, "^[A-Za-z_][A-Za-z0-9_]*$", RegexOptions.CultureInvariant))
                {
                    throw new CheckverException($"Invalid variable name '{name}'.");
                }
                if (ReservedNames.Contains(name))
                {
                    throw new CheckverException($"Variable name '{name}' uses a reserved namespace.");
                }
                definitions[name] = property.Value;
            }

            var resolving = new HashSet<string>(StringComparer.Ordinal);
            foreach (var name in definitions.Keys)
            {
                ResolveVariable(name, definitions, all, resolving, candidate);
            }
            return all;
        }

        private static string ResolveVariable(
            string name,
            IReadOnlyDictionary<string, JNode?> definitions,
            Dictionary<string, string> all,
            HashSet<string> resolving,
            Candidate candidate)
        {
            if (all.TryGetValue(name, out var existing)) return existing;
            if (!definitions.TryGetValue(name, out var definition)) throw new CheckverException($"Unknown variable '{name}'.");
            if (!resolving.Add(name)) throw new CheckverException($"Circular variable dependency detected at '{name}'.");
            try
            {
                string value;
                try
                {
                    value = EvaluateDefinition(name, definition, definitions, all, resolving, candidate);
                }
                catch (CheckverException) { throw; }
                catch (Exception exception)
                {
                    throw new CheckverException($"Variable '{name}' failed: {exception.Message}", exception);
                }
                all[name] = value;
                return value;
            }
            finally
            {
                resolving.Remove(name);
            }
        }

        private static string EvaluateDefinition(
            string name,
            JNode? definition,
            IReadOnlyDictionary<string, JNode?> definitions,
            Dictionary<string, string> all,
            HashSet<string> resolving,
            Candidate candidate)
        {
            if (definition is JString template)
            {
                RenderWithDependencies(template.Value, definitions, all, resolving, candidate);
                try { return TemplateEngine.Render(template.Value, all); }
                catch (TemplateRenderException exception) { throw new CheckverException($"Variable '{name}' template failed: {exception.Message}", exception); }
            }
            if (definition is not JObject obj)
            {
                throw new CheckverException($"Variable '{name}' must be a template string or an object definition.");
            }

            var allowed = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            {
                "from", "jsonpath", "xpath", "regex", "replace", "transforms"
            };
            foreach (var property in obj.Properties)
            {
                if (!allowed.Contains(property.Key)) throw new CheckverException($"Unsupported field '{property.Key}' in variable '{name}'.");
            }

            var from = obj.GetStringOrNull("from");
            var jsonPath = obj.GetStringOrNull("jsonpath");
            var xpath = obj.GetStringOrNull("xpath");
            var origins = (string.IsNullOrWhiteSpace(from) ? 0 : 1) +
                          (string.IsNullOrWhiteSpace(jsonPath) ? 0 : 1) +
                          (string.IsNullOrWhiteSpace(xpath) ? 0 : 1);
            if (origins != 1)
            {
                throw new CheckverException($"Variable '{name}' must define exactly one origin: from, jsonpath or xpath.");
            }

            List<string> inputs;
            if (!string.IsNullOrWhiteSpace(from))
            {
                RenderWithDependencies(from!, definitions, all, resolving, candidate);
                try { inputs = new List<string> { TemplateEngine.Render(from!, all) }; }
                catch (TemplateRenderException exception) { throw new CheckverException($"Variable '{name}' from template failed: {exception.Message}", exception); }
            }
            else if (!string.IsNullOrWhiteSpace(jsonPath))
            {
                if (candidate.Item?.Data == null) throw new CheckverException($"Variable '{name}' jsonpath requires selected source data.");
                inputs = JsonPathEvaluator.EvaluateTextValues(candidate.Item.Data, jsonPath!).ToList();
            }
            else
            {
                if (candidate.Item == null) throw new CheckverException($"Variable '{name}' xpath requires selected source item.");
                var xml = candidate.Item.Data is JString dataText ? dataText.Value : candidate.Item.Value ?? string.Empty;
                inputs = XPathEvaluator.EvaluateTextValues(xml, xpath!).ToList();
            }

            var regexText = obj.GetStringOrNull("regex");
            var replace = obj.GetStringOrNull("replace");
            if (!string.IsNullOrWhiteSpace(replace) && string.IsNullOrWhiteSpace(regexText))
            {
                throw new CheckverException($"Variable '{name}' replace requires regex.");
            }

            List<string> values;
            if (!string.IsNullOrWhiteSpace(regexText))
            {
                var regex = CompileRegex(regexText!, $"variable '{name}' regex");
                var groupNames = regex.GetGroupNames();
                values = new List<string>();
                foreach (var input in inputs)
                {
                    foreach (Match match in regex.Matches(input ?? string.Empty))
                    {
                        if (!match.Success) continue;
                        string result;
                        if (!string.IsNullOrWhiteSpace(replace))
                        {
                            try { result = match.Result(replace!); }
                            catch (Exception exception) { throw new CheckverException($"Variable '{name}' replace failed: {exception.Message}", exception); }
                        }
                        else if (groupNames.Contains("value") && match.Groups["value"].Success)
                        {
                            result = match.Groups["value"].Value;
                        }
                        else if (match.Groups.Count > 1)
                        {
                            result = match.Groups[1].Value;
                        }
                        else
                        {
                            result = match.Value;
                        }
                        values.Add(result);
                    }
                }
            }
            else
            {
                values = inputs;
            }

            if (values.Count != 1)
            {
                throw new CheckverException($"Variable '{name}' must produce exactly one value, got {values.Count}.");
            }
            var value = values[0];

            if (obj.ContainsKey("transforms"))
            {
                if (obj["transforms"] is not JArray transforms)
                {
                    throw new CheckverException($"Variable '{name}' transforms must be an array.");
                }
                foreach (var step in transforms.Items)
                {
                    if (step is not JObject stepObj) throw new CheckverException($"Variable '{name}' transform steps must be objects.");
                    foreach (var property in stepObj.Properties)
                    {
                        if (!string.Equals(property.Key, "regex", StringComparison.OrdinalIgnoreCase) &&
                            !string.Equals(property.Key, "replace", StringComparison.OrdinalIgnoreCase))
                        {
                            throw new CheckverException($"Unsupported transform field '{property.Key}' in variable '{name}'.");
                        }
                    }
                    var stepRegex = stepObj.GetStringOrNull("regex");
                    var stepReplace = stepObj.GetStringOrNull("replace");
                    if (string.IsNullOrWhiteSpace(stepRegex) || stepReplace == null)
                    {
                        throw new CheckverException($"Variable '{name}' transform requires regex and replace.");
                    }
                    var regex = CompileRegex(stepRegex!, $"variable '{name}' transform regex");
                    try { value = regex.Replace(value, stepReplace!); }
                    catch (Exception exception) { throw new CheckverException($"Variable '{name}' transform failed: {exception.Message}", exception); }
                }
            }

            return value;
        }

        private static void RenderWithDependencies(
            string template,
            IReadOnlyDictionary<string, JNode?> definitions,
            Dictionary<string, string> all,
            HashSet<string> resolving,
            Candidate candidate)
        {
            foreach (var reference in TemplateEngine.GetReferencedVariables(template))
            {
                if (all.ContainsKey(reference)) continue;
                if (definitions.ContainsKey(reference))
                {
                    ResolveVariable(reference, definitions, all, resolving, candidate);
                }
            }
        }

        private static Regex CompileRegex(string pattern, string context)
        {
            try { return new Regex(pattern, RegexOptions.CultureInvariant, TimeSpan.FromSeconds(5)); }
            catch (ArgumentException exception) { throw new CheckverException($"Invalid {context}: {exception.Message}", exception); }
        }
    }
}
