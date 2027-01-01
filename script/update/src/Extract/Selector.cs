#nullable enable
using System;
using System.Collections.Generic;
using System.Linq;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;

namespace Abyss.Checkver.Extract
{
    public sealed class SelectConfig
    {
        public string? Max { get; init; }
        public string Order { get; init; } = "auto";
        public string Pick { get; init; } = "first";

        public static SelectConfig Parse(JObject? obj)
        {
            if (obj == null) return new SelectConfig();
            var allowed = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "max", "order", "pick" };
            foreach (var property in obj.Properties)
            {
                if (!allowed.Contains(property.Key)) throw new CheckverException($"Unsupported select field '{property.Key}'.");
            }
            var max = obj.GetStringOrNull("max");
            var order = (obj.GetStringOrNull("order") ?? "auto").Trim().ToLowerInvariant();
            var pick = (obj.GetStringOrNull("pick") ?? "first").Trim().ToLowerInvariant();
            if (order != "auto" && order != "version-desc" && order != "version-asc" && order != "source")
            {
                throw new CheckverException($"Unsupported select.order '{order}'. Supported values: auto, version-desc, version-asc, source.");
            }
            if (pick != "first" && pick != "last")
            {
                throw new CheckverException($"Unsupported select.pick '{pick}'. Supported values: first, last.");
            }
            return new SelectConfig { Max = string.IsNullOrWhiteSpace(max) ? null : max!.Trim(), Order = order, Pick = pick };
        }
    }

    public sealed class SelectionOutcome
    {
        public Candidate? Candidate { get; init; }
        public bool FilteredByMax { get; init; }
    }

    public static class CandidateSelector
    {
        public static SelectionOutcome Select(IReadOnlyList<Candidate> candidates, SelectConfig config, bool isDocumentSource)
        {
            ArgumentNullException.ThrowIfNull(candidates);
            ArgumentNullException.ThrowIfNull(config);
            if (candidates.Count == 0) return new SelectionOutcome { Candidate = null };

            IEnumerable<Candidate> ordered;
            var order = config.Order == "auto" ? (isDocumentSource ? "source" : "version-desc") : config.Order;
            switch (order)
            {
                case "version-desc":
                    ordered = candidates.OrderByDescending(candidate => candidate.Version, VersionStringComparer.Instance);
                    break;
                case "version-asc":
                    ordered = candidates.OrderBy(candidate => candidate.Version, VersionStringComparer.Instance);
                    break;
                case "source":
                    ordered = candidates;
                    break;
                default:
                    throw new CheckverException($"Unsupported select.order '{order}'.");
            }

            var filtered = ordered.ToList();
            if (!string.IsNullOrWhiteSpace(config.Max))
            {
                filtered = filtered.Where(candidate => VersionHelper.IsLessOrEqualMax(candidate.Version, config.Max)).ToList();
                if (filtered.Count == 0)
                {
                    return new SelectionOutcome { Candidate = null, FilteredByMax = true };
                }
            }

            var selected = config.Pick == "last" ? filtered[filtered.Count - 1] : filtered[0];
            return new SelectionOutcome { Candidate = selected };
        }

        private sealed class VersionStringComparer : IComparer<string>
        {
            public static VersionStringComparer Instance { get; } = new VersionStringComparer();

            public int Compare(string? x, string? y)
            {
                return VersionHelper.Compare(x, y);
            }
        }
    }
}
