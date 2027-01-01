#nullable enable

using System;
using System.Collections.Generic;
using Abyss.Checkver.Core;
using Abyss.Checkver.Net;
using Abyss.Checkver.Sources.Git.Hosts;

namespace Abyss.Checkver.Sources.Git
{
    public static class GitHostRegistry
    {
        public static IGitHost Create(string? host, HttpFetcher fetcher)
        {
            ArgumentNullException.ThrowIfNull(fetcher);
            var normalized = string.IsNullOrWhiteSpace(host) ? "github" : host!.Trim().ToLowerInvariant();
            switch (normalized)
            {
                case "github": return new GitHubHost(fetcher);
                case "gitlab": return new GitLabHost(fetcher);
                case "gitee": return new GiteeHost(fetcher);
                case "atomgit": return new AtomGitHost(fetcher);
                case "codeberg": return new CodebergHost(fetcher);
                default: throw new CheckverException($"Unsupported git host '{host}'. Supported hosts: github, gitlab, gitee, atomgit, codeberg.");
            }
        }

        public static IReadOnlyList<string> SupportedHosts { get; } = new[] { "github", "gitlab", "gitee", "atomgit", "codeberg" };
    }
}
