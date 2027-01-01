#nullable enable

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Numerics;
using System.Text.RegularExpressions;

namespace Abyss.Checkver.Core
{
    public static class VersionHelper
    {
        private static readonly Regex LeadingVRegex = new Regex(@"(?<![A-Za-z0-9_])[vV](?=\d+\.)", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        private static readonly Regex VersionCharsRegex = new Regex(@"^[A-Za-z0-9_.+\-]+$", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        private static readonly Regex SeparatorRegex = new Regex(@"[._-]", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        private static readonly Regex ParsedRegex = new Regex(@"^(\d+(?:[.\-+_]\d+)*)(.*)$", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        private static readonly Regex HeadTailRegex = new Regex(@"^(\d+\.\d+(?:\.\d+)?)(.*)$", RegexOptions.Compiled | RegexOptions.CultureInvariant);

        public static string Normalize(string? version)
        {
            if (string.IsNullOrEmpty(version)) return string.Empty;
            return LeadingVRegex.Replace(version.Trim(), string.Empty);
        }

        public static bool HasValidVersionChars(string? version)
        {
            return !string.IsNullOrEmpty(version) && VersionCharsRegex.IsMatch(version);
        }

        public static bool IsVersionLike(string? version)
        {
            var normalized = Normalize(version);
            return HasValidVersionChars(normalized) && Parse(normalized).Parsed;
        }

        public static Dictionary<string, string> CreateVersionViews(string version)
        {
            var normalized = Normalize(version);
            var views = new Dictionary<string, string>(StringComparer.Ordinal)
            {
                ["version"] = normalized
            };

            var dashIndex = normalized.IndexOf('-');
            var firstPart = dashIndex >= 0 ? normalized.Substring(0, dashIndex) : normalized;
            var pre = dashIndex >= 0 ? normalized.Substring(dashIndex + 1) : string.Empty;
            var parts = firstPart.Split('.');

            views["version.major"] = parts.Length > 0 ? parts[0] : string.Empty;
            views["version.minor"] = parts.Length > 1 ? parts[1] : string.Empty;
            views["version.patch"] = parts.Length > 2 ? parts[2] : string.Empty;
            views["version.build"] = parts.Length > 3 ? parts[3] : string.Empty;
            views["version.pre"] = pre;
            views["version.dot"] = SeparatorRegex.Replace(normalized, ".");
            views["version.underscore"] = SeparatorRegex.Replace(normalized, "_");
            views["version.dash"] = SeparatorRegex.Replace(normalized, "-");
            views["version.clean"] = SeparatorRegex.Replace(normalized, string.Empty);

            var headTail = HeadTailRegex.Match(normalized);
            if (headTail.Success)
            {
                views["version.head"] = headTail.Groups[1].Value;
                views["version.tail"] = headTail.Groups[2].Value;
            }

            return views;
        }

        public static int Compare(string? left, string? right)
        {
            var a = Parse(left);
            var b = Parse(right);

            if (!a.Parsed || !b.Parsed)
            {
                return string.Compare(Normalize(left), Normalize(right), StringComparison.OrdinalIgnoreCase);
            }

            return CompareParsed(a, b);
        }

        public static bool IsLessOrEqualMax(string? version, string? maxVersion)
        {
            if (string.IsNullOrWhiteSpace(maxVersion)) return true;

            var candidate = Parse(version);
            var max = Parse(maxVersion);
            if (!candidate.Parsed || !max.Parsed)
            {
                return string.Compare(Normalize(version), Normalize(maxVersion), StringComparison.OrdinalIgnoreCase) <= 0;
            }

            var maxSegments = max.Numbers.Length;
            for (var i = 0; i < maxSegments; i++)
            {
                var candidateNumber = i < candidate.Numbers.Length ? candidate.Numbers[i] : BigInteger.Zero;
                var maxNumber = max.Numbers[i];
                var comparison = candidateNumber.CompareTo(maxNumber);
                if (comparison != 0) return comparison < 0;
            }

            if (string.IsNullOrEmpty(max.Suffix)) return true;
            return CompareSuffix(candidate.Suffix, max.Suffix) <= 0;
        }

        private static ParsedVersion Parse(string? version)
        {
            var normalized = Normalize(version);
            var match = ParsedRegex.Match(normalized);
            if (!match.Success) return new ParsedVersion(false, Array.Empty<BigInteger>(), string.Empty);

            var numberParts = match.Groups[1].Value.Split(new[] { '.', '-', '_', '+' }, StringSplitOptions.RemoveEmptyEntries);
            var numbers = new BigInteger[numberParts.Length];
            for (var i = 0; i < numberParts.Length; i++)
            {
                if (!BigInteger.TryParse(numberParts[i], NumberStyles.None, CultureInfo.InvariantCulture, out numbers[i]))
                {
                    return new ParsedVersion(false, Array.Empty<BigInteger>(), string.Empty);
                }
            }

            return new ParsedVersion(true, numbers, match.Groups[2].Value);
        }

        private static int CompareParsed(ParsedVersion a, ParsedVersion b)
        {
            var count = Math.Max(a.Numbers.Length, b.Numbers.Length);
            for (var i = 0; i < count; i++)
            {
                var left = i < a.Numbers.Length ? a.Numbers[i] : BigInteger.Zero;
                var right = i < b.Numbers.Length ? b.Numbers[i] : BigInteger.Zero;
                var comparison = left.CompareTo(right);
                if (comparison != 0) return comparison;
            }

            return CompareSuffix(a.Suffix, b.Suffix);
        }

        private static int CompareSuffix(string a, string b)
        {
            var aEmpty = string.IsNullOrEmpty(a);
            var bEmpty = string.IsNullOrEmpty(b);
            if (aEmpty && bEmpty) return 0;
            // A release version is newer than the same numeric version with a pre-release suffix.
            if (aEmpty) return 1;
            if (bEmpty) return -1;
            return string.Compare(a, b, StringComparison.OrdinalIgnoreCase);
        }

        private sealed class ParsedVersion
        {
            public ParsedVersion(bool parsed, BigInteger[] numbers, string suffix)
            {
                Parsed = parsed;
                Numbers = numbers;
                Suffix = suffix;
            }

            public bool Parsed { get; }
            public BigInteger[] Numbers { get; }
            public string Suffix { get; }
        }
    }
}
