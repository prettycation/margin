#nullable enable
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;

namespace Abyss.Checkver.Extract
{
    public static class JsonPathEvaluator
    {
        public static IReadOnlyList<JNode> Evaluate(JNode root, string expression)
        {
            ArgumentNullException.ThrowIfNull(root);
            if (string.IsNullOrWhiteSpace(expression)) throw new CheckverException("JSONPath expression must not be empty.");

            var segments = Parse(expression.Trim());
            IReadOnlyList<JNode> current = new[] { root };
            foreach (var segment in segments)
            {
                current = Apply(current, segment);
                if (current.Count == 0) break;
            }
            return current;
        }

        private static IReadOnlyList<JNode> Apply(IReadOnlyList<JNode> current, PathSegment segment)
        {
            var result = new List<JNode>();
            foreach (var node in current)
            {
                switch (segment.Kind)
                {
                    case SegmentKind.Property:
                        ApplyProperty(node, segment, result);
                        break;
                    case SegmentKind.Index:
                        ApplyIndex(node, segment, result);
                        break;
                    case SegmentKind.Filter:
                        ApplyFilter(node, segment, result);
                        break;
                    case SegmentKind.Wildcard:
                        ApplyWildcard(node, segment, result);
                        break;
                    default:
                        throw new InvalidOperationException("Unsupported JSONPath segment kind.");
                }
            }
            return result;
        }

        private static void ApplyProperty(JNode node, PathSegment segment, List<JNode> result)
        {
            if (segment.Recursive)
            {
                foreach (var descendant in EnumerateSelfAndDescendants(node))
                {
                    if (descendant is JObject obj)
                    {
                        foreach (var property in obj.Properties)
                        {
                            if (segment.MatchesPropertyName(property.Key)) result.Add(property.Value ?? JNull.Instance);
                        }
                    }
                }
                return;
            }

            if (node is JObject currentObject)
            {
                foreach (var property in currentObject.Properties)
                {
                    if (segment.MatchesPropertyName(property.Key)) result.Add(property.Value ?? JNull.Instance);
                }
            }
        }

        private static void ApplyIndex(JNode node, PathSegment segment, List<JNode> result)
        {
            if (segment.Recursive)
            {
                foreach (var descendant in EnumerateSelfAndDescendants(node))
                {
                    if (descendant is JArray array) AddIndex(array, segment.Index, result);
                }
                return;
            }
            if (node is JArray currentArray) AddIndex(currentArray, segment.Index, result);
        }

        private static void AddIndex(JArray array, int index, List<JNode> result)
        {
            var actual = index < 0 ? array.Count + index : index;
            if (actual >= 0 && actual < array.Count) result.Add(array[actual] ?? JNull.Instance);
        }

        private static void ApplyWildcard(JNode node, PathSegment segment, List<JNode> result)
        {
            if (segment.Recursive)
            {
                foreach (var descendant in EnumerateSelfAndDescendants(node)) AddChildren(descendant, result);
                return;
            }
            AddChildren(node, result);
        }

        private static void AddChildren(JNode node, List<JNode> result)
        {
            if (node is JObject obj)
            {
                foreach (var property in obj.Properties) result.Add(property.Value ?? JNull.Instance);
            }
            else if (node is JArray array)
            {
                foreach (var item in array.Items) result.Add(item ?? JNull.Instance);
            }
        }

        private static void ApplyFilter(JNode node, PathSegment segment, List<JNode> result)
        {
            IEnumerable<JNode> candidates = segment.Recursive
                ? EnumerateAllNodes(node)
                : EnumerateFilterChildren(node);
            foreach (var candidate in candidates)
            {
                if (segment.Predicate != null && segment.Predicate(candidate)) result.Add(candidate);
            }
        }

        private static IEnumerable<JNode> EnumerateFilterChildren(JNode node)
        {
            if (node is JArray array)
            {
                foreach (var item in array.Items)
                {
                    if (item != null) yield return item;
                }
            }
            else if (node is JObject obj)
            {
                yield return obj;
                foreach (var property in obj.Properties)
                {
                    if (property.Value != null) yield return property.Value;
                }
            }
        }

        private static IEnumerable<JNode> EnumerateSelfAndDescendants(JNode node)
        {
            yield return node;
            if (node is JObject obj)
            {
                foreach (var property in obj.Properties)
                {
                    if (property.Value == null) continue;
                    foreach (var descendant in EnumerateSelfAndDescendants(property.Value)) yield return descendant;
                }
            }
            else if (node is JArray array)
            {
                foreach (var item in array.Items)
                {
                    if (item == null) continue;
                    foreach (var descendant in EnumerateSelfAndDescendants(item)) yield return descendant;
                }
            }
        }

        private static IEnumerable<JNode> EnumerateAllNodes(JNode node)
        {
            yield return node;
            if (node is JObject obj)
            {
                foreach (var property in obj.Properties)
                {
                    if (property.Value == null) continue;
                    foreach (var descendant in EnumerateAllNodes(property.Value)) yield return descendant;
                }
            }
            else if (node is JArray array)
            {
                foreach (var item in array.Items)
                {
                    if (item == null) continue;
                    foreach (var descendant in EnumerateAllNodes(item)) yield return descendant;
                }
            }
        }

        private static List<PathSegment> Parse(string expression)
        {
            if (expression.Length == 0 || expression[0] != '$')
            {
                throw new CheckverException($"JSONPath expression must start with '$': '{expression}'.");
            }

            var segments = new List<PathSegment>();
            var index = 1;
            while (index < expression.Length)
            {
                var recursive = false;
                if (expression[index] == '.')
                {
                    index++;
                    if (index < expression.Length && expression[index] == '.')
                    {
                        recursive = true;
                        index++;
                    }
                    if (index >= expression.Length) throw new CheckverException($"Invalid JSONPath expression '{expression}'.");
                    if (expression[index] == '[')
                    {
                        // handled below by bracket parser
                        index--;
                        // reconstruct state: bracket follows recursive descent; parse bracket with recursive flag
                        index++;
                        var bracketSegment = ParseBracket(expression, ref index, recursive);
                        segments.Add(bracketSegment);
                        continue;
                    }
                    if (expression[index] == '*')
                    {
                        index++;
                        segments.Add(new PathSegment(SegmentKind.Wildcard, recursive));
                        continue;
                    }
                    var nameStart = index;
                    while (index < expression.Length && expression[index] != '.' && expression[index] != '[') index++;
                    var name = expression.Substring(nameStart, index - nameStart);
                    if (name.Length == 0) throw new CheckverException($"Invalid JSONPath expression '{expression}'.");
                    segments.Add(new PathSegment(SegmentKind.Property, recursive, name));
                }
                else if (expression[index] == '[')
                {
                    segments.Add(ParseBracket(expression, ref index, recursive: false));
                }
                else
                {
                    throw new CheckverException($"Invalid JSONPath expression '{expression}' at position {index}.");
                }
            }
            return segments;
        }

        private static PathSegment ParseBracket(string expression, ref int index, bool recursive)
        {
            if (expression[index] != '[') throw new CheckverException($"Invalid JSONPath expression '{expression}'.");
            index++;
            var start = index;
            var quote = '\0';
            var depth = 0;
            while (index < expression.Length)
            {
                var c = expression[index];
                if (quote != '\0')
                {
                    if (c == '\\')
                    {
                        index += 2;
                        continue;
                    }
                    if (c == quote) quote = '\0';
                    index++;
                    continue;
                }
                if (c == '\'' || c == '"')
                {
                    quote = c;
                    index++;
                    continue;
                }
                if (c == '(') depth++;
                else if (c == ')') depth--;
                else if (c == ']' && depth == 0)
                {
                    break;
                }
                index++;
            }
            if (index >= expression.Length) throw new CheckverException($"Unterminated bracket in JSONPath expression '{expression}'.");
            var inner = expression.Substring(start, index - start).Trim();
            index++; // skip ]
            if (inner.Length == 0) throw new CheckverException($"Empty bracket in JSONPath expression '{expression}'.");

            if (inner == "*") return new PathSegment(SegmentKind.Wildcard, recursive);
            if (inner.StartsWith("?(", StringComparison.Ordinal) && inner.EndsWith(")", StringComparison.Ordinal))
            {
                var predicateText = inner.Substring(2, inner.Length - 3);
                return new PathSegment(SegmentKind.Filter, recursive, (string?)null, ParsePredicate(predicateText));
            }
            if (int.TryParse(inner, NumberStyles.Integer, CultureInfo.InvariantCulture, out var arrayIndex))
            {
                return new PathSegment(SegmentKind.Index, recursive, (string?)null, null, arrayIndex);
            }

            var names = ParseQuotedNames(inner, expression);
            return new PathSegment(SegmentKind.Property, recursive, names);
        }

        private static IReadOnlyList<string> ParseQuotedNames(string inner, string expression)
        {
            var names = new List<string>();
            var i = 0;
            while (i < inner.Length)
            {
                while (i < inner.Length && (char.IsWhiteSpace(inner[i]) || inner[i] == ',')) i++;
                if (i >= inner.Length) break;
                var quote = inner[i];
                if (quote != '\'' && quote != '"')
                {
                    throw new CheckverException($"Unsupported bracket key syntax in JSONPath expression '{expression}': '{inner}'.");
                }
                i++;
                var builder = new StringBuilder();
                while (i < inner.Length && inner[i] != quote)
                {
                    if (inner[i] == '\\' && i + 1 < inner.Length)
                    {
                        i++;
                    }
                    builder.Append(inner[i]);
                    i++;
                }
                if (i >= inner.Length) throw new CheckverException($"Unterminated string in JSONPath expression '{expression}'.");
                i++;
                names.Add(builder.ToString());
            }
            if (names.Count == 0) throw new CheckverException($"Empty property list in JSONPath expression '{expression}'.");
            return names;
        }

        private static Func<JNode, bool> ParsePredicate(string text)
        {
            var match = System.Text.RegularExpressions.Regex.Match(
                text,
                @"^\s*@\.([A-Za-z_][A-Za-z0-9_\-]*)\s*(==|!=)\s*(.+?)\s*$",
                System.Text.RegularExpressions.RegexOptions.CultureInvariant);
            if (!match.Success) throw new CheckverException($"Unsupported JSONPath predicate '?({text})'.");
            var propertyName = match.Groups[1].Value;
            var op = match.Groups[2].Value;
            var literalText = match.Groups[3].Value.Trim();
            var literal = ParseLiteral(literalText);
            return node =>
            {
                if (node is not JObject obj) return false;
                if (!obj.ContainsKey(propertyName)) return op == "!=";
                var actual = obj[propertyName] ?? JNull.Instance;
                var equal = AreEqual(actual, literal);
                return op == "==" ? equal : !equal;
            };
        }

        private static JNode ParseLiteral(string text)
        {
            if (text == "true") return new JBool(true);
            if (text == "false") return new JBool(false);
            if (text == "null") return JNull.Instance;
            if (text.Length >= 2 && ((text[0] == '\'' && text[^1] == '\'') || (text[0] == '"' && text[^1] == '"')))
            {
                return new JString(text.Substring(1, text.Length - 2).Replace("\\'", "'").Replace("\\\"", "\""));
            }
            if (decimal.TryParse(text, NumberStyles.Number, CultureInfo.InvariantCulture, out _))
            {
                return new JNumber(text);
            }
            throw new CheckverException($"Unsupported JSONPath literal '{text}'.");
        }

        private static bool AreEqual(JNode actual, JNode expected)
        {
            if (actual is JString a && expected is JString b) return string.Equals(a.Value, b.Value, StringComparison.Ordinal);
            if (actual is JNumber an && expected is JNumber en)
            {
                return decimal.TryParse(an.RawText, NumberStyles.Number, CultureInfo.InvariantCulture, out var left) &&
                       decimal.TryParse(en.RawText, NumberStyles.Number, CultureInfo.InvariantCulture, out var right) &&
                       left == right;
            }
            if (actual is JBool ab && expected is JBool eb) return ab.Value == eb.Value;
            if (actual is JNull && expected is JNull) return true;
            return false;
        }

        private static string ToText(JNode node)
        {
            return node switch
            {
                JString s => s.Value,
                JNumber n => n.RawText,
                JBool b => b.Value ? "true" : "false",
                JNull => string.Empty,
                _ => throw new CheckverException("JSONPath selected a non-scalar value.")
            };
        }

        public static string[] EvaluateTextValues(JNode root, string expression)
        {
            var nodes = Evaluate(root, expression);
            var result = new string[nodes.Count];
            for (var i = 0; i < nodes.Count; i++) result[i] = ToText(nodes[i]);
            return result;
        }

        private enum SegmentKind { Property, Index, Filter, Wildcard }

        private sealed class PathSegment
        {
            public PathSegment(SegmentKind kind, bool recursive, string? propertyName = null, Func<JNode, bool>? predicate = null, int index = 0)
                : this(kind, recursive, propertyName == null ? Array.Empty<string>() : new[] { propertyName }, predicate, index) { }

            public PathSegment(SegmentKind kind, bool recursive, IReadOnlyList<string> propertyNames, Func<JNode, bool>? predicate = null, int index = 0)
            {
                Kind = kind;
                Recursive = recursive;
                PropertyNames = propertyNames;
                Predicate = predicate;
                Index = index;
            }

            public SegmentKind Kind { get; }
            public bool Recursive { get; }
            public IReadOnlyList<string> PropertyNames { get; }
            public Func<JNode, bool>? Predicate { get; }
            public int Index { get; }

            public bool MatchesPropertyName(string name)
            {
                foreach (var propertyName in PropertyNames)
                {
                    if (string.Equals(propertyName, name, StringComparison.Ordinal)) return true;
                }
                return false;
            }
        }
    }
}
