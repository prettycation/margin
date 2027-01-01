#nullable enable

using System;
using System.Collections.Generic;

namespace Abyss.Checkver.Net
{
    public static class TokenStore
    {
        private static readonly Dictionary<string, string> EnvironmentNames = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            ["github"] = "GITHUB_TOKEN",
            ["gitlab"] = "GITLAB_TOKEN",
            ["gitee"] = "GITEE_TOKEN",
            ["atomgit"] = "ATOMGIT_TOKEN",
            ["codeberg"] = "CODEBERG_TOKEN"
        };

        public static string? GetToken(string host)
        {
            if (string.IsNullOrWhiteSpace(host)) return null;
            if (!EnvironmentNames.TryGetValue(host, out var name)) return null;
            var value = Environment.GetEnvironmentVariable(name);
            return string.IsNullOrWhiteSpace(value) ? null : value.Trim();
        }
    }
}
