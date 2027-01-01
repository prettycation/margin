#nullable enable
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;

namespace Abyss.Checkver.Sources
{
    public delegate Task<string> ScriptRunner(string script, CancellationToken cancellationToken);

    public static class ScriptSource
    {
        public static async Task<SourceResult> FetchAsync(JObject config, ScriptRunner? runner, CancellationToken cancellationToken = default)
        {
            ArgumentNullException.ThrowIfNull(config);
            foreach (var property in config.Properties)
            {
                if (!string.Equals(property.Key, "type", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(property.Key, "script", StringComparison.OrdinalIgnoreCase))
                {
                    throw new CheckverException($"Unsupported script source field '{property.Key}'.");
                }
            }
            if (runner == null) throw new CheckverException("script source requires a PowerShell script runner callback.");

            var scriptNode = config["script"];
            string script;
            if (scriptNode is JString scriptText)
            {
                script = scriptText.Value;
            }
            else if (scriptNode is JArray scriptArray)
            {
                var lines = new List<string>();
                foreach (var line in scriptArray.Items)
                {
                    if (line is not JString lineText) throw new CheckverException("source.script array items must be strings.");
                    lines.Add(lineText.Value);
                }
                script = string.Join("\n", lines);
            }
            else
            {
                throw new CheckverException("source.script must be a string or an array of strings.");
            }
            if (string.IsNullOrWhiteSpace(script)) throw new CheckverException("source.script must not be empty.");

            var output = await runner(script, cancellationToken).ConfigureAwait(false);
            var result = new SourceResult();
            result.Items.Add(new SourceItem
            {
                Value = output ?? string.Empty,
                Kind = SourceItemKind.Document,
                Data = null
            });
            return result;
        }
    }
}
