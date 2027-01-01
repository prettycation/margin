#nullable enable

using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;

namespace Abyss.Checkver.Core
{
    public sealed class TemplateRenderException : Exception
    {
        public TemplateRenderException(string message) : base(message) { }
        public TemplateRenderException(string message, Exception innerException) : base(message, innerException) { }
    }

    public static class TemplateEngine
    {
        // Standard authoring form is {{ name }} (single spaces); the runtime accepts optional horizontal whitespace for robustness.
        private static readonly Regex PlaceholderRegex = new Regex(
            @"\{\{[ \t]*([A-Za-z_][A-Za-z0-9_-]*(?:\.[A-Za-z_][A-Za-z0-9_-]*)*)[ \t]*\}\}",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        public static IReadOnlyList<string> GetReferencedVariables(string template)
        {
            ArgumentNullException.ThrowIfNull(template);
            var result = new List<string>();
            foreach (Match match in PlaceholderRegex.Matches(template))
            {
                result.Add(match.Groups[1].Value);
            }
            return result;
        }

        public static string Render(string template, IReadOnlyDictionary<string, string> variables)
        {
            ArgumentNullException.ThrowIfNull(template);
            ArgumentNullException.ThrowIfNull(variables);

            return PlaceholderRegex.Replace(template, match =>
            {
                var name = match.Groups[1].Value;
                if (!variables.TryGetValue(name, out var value))
                {
                    throw new TemplateRenderException($"Unknown template variable '{{{{ {name} }}}}'.");
                }
                return value ?? string.Empty;
            });
        }
    }
}
