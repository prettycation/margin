#nullable enable

using System;
using System.Collections.Generic;
using Abyss.Checkver.Json;

namespace Abyss.Checkver.Core
{
    public enum SourceItemKind
    {
        Version,
        Document
    }

    public sealed class SourceItem
    {
        public string Value { get; set; } = string.Empty;
        public SourceItemKind Kind { get; set; } = SourceItemKind.Version;
        public JNode? Data { get; set; }
        public Dictionary<string, string> Variables { get; } = new Dictionary<string, string>(StringComparer.Ordinal);
    }

    public sealed class SourceResult
    {
        public List<SourceItem> Items { get; } = new List<SourceItem>();
    }

    public sealed class Candidate
    {
        public string Version { get; set; } = string.Empty;
        public SourceItem? Item { get; set; }
        public Dictionary<string, string> Variables { get; } = new Dictionary<string, string>(StringComparer.Ordinal);
    }

    public sealed class CheckResult
    {
        public string Version { get; set; } = string.Empty;
        public Dictionary<string, string> Variables { get; } = new Dictionary<string, string>(StringComparer.Ordinal);
        public HashSet<string> MissingAssets { get; } = new HashSet<string>(StringComparer.Ordinal);
        public string? SourceType { get; set; }
        public SourceResult? SourceResult { get; set; }
        public Json.JObject? SelectedData { get; set; }
    }

    public sealed class CheckOutcome
    {
        public CheckResult? Result { get; set; }
        public string? Warning { get; set; }
        public bool FilteredByMax { get; set; }
    }
}
