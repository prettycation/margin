#nullable enable

using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Json;

namespace Abyss.Checkver.Sources.Git
{
    public enum GitChannel
    {
        Latest,
        Stable,
        Preview,
        Newest
    }

    public sealed class GitAsset
    {
        public string Name { get; set; } = string.Empty;
        public string Url { get; set; } = string.Empty;
        public long? Size { get; set; }
        public string? Digest { get; set; }
        public DateTimeOffset? UpdatedAt { get; set; }
    }

    public sealed class GitRelease
    {
        public string Tag { get; set; } = string.Empty;
        public string Name { get; set; } = string.Empty;
        public string Body { get; set; } = string.Empty;
        public bool Draft { get; set; }
        public bool Prerelease { get; set; }
        public DateTimeOffset? PublishedAt { get; set; }
        public List<GitAsset> Assets { get; } = new List<GitAsset>();
    }

    public sealed class GitTag
    {
        public string Name { get; set; } = string.Empty;
        public string? Sha { get; set; }
    }

    public sealed class GitCommit
    {
        public string Sha { get; set; } = string.Empty;
        public string ShortSha { get; set; } = string.Empty;
        public DateTimeOffset Date { get; set; }
        public string Message { get; set; } = string.Empty;
        public string Author { get; set; } = string.Empty;
    }

    public interface IGitHost
    {
        string Name { get; }

        string? BuildReleaseDownloadBase(string repo, string tag);

        Task<IReadOnlyList<GitRelease>> GetReleasesAsync(string repo, GitChannel channel, CancellationToken cancellationToken = default);

        Task<GitRelease> GetReleaseByTagAsync(string repo, string tag, CancellationToken cancellationToken = default);

        Task<IReadOnlyList<GitTag>> GetTagsAsync(string repo, CancellationToken cancellationToken = default);

        Task<IReadOnlyList<GitCommit>> GetCommitsAsync(string repo, string? branch, IReadOnlyList<string> paths, CancellationToken cancellationToken = default);
    }

    public static class GitHostHelpers
    {
        private static readonly Regex PrereleaseHintRegex = new Regex(
            @"(?i)(?:^|[._\-])(alpha|beta|preview|pre|rc|dev|nightly|canary|insider)(?:[._\-]?\d*)",
            RegexOptions.Compiled | RegexOptions.CultureInvariant);

        public static string NormalizeRepo(string repo)
        {
            if (string.IsNullOrWhiteSpace(repo)) throw new ArgumentException("Repository must not be empty.", nameof(repo));
            var normalized = repo.Trim().Trim('/');
            if (normalized.Length == 0 || normalized.Contains(" ") || normalized.Contains("\t") || normalized.Contains("\r") || normalized.Contains("\n"))
            {
                throw new ArgumentException($"Invalid repository '{repo}'.", nameof(repo));
            }
            if (!normalized.Contains("/")) throw new ArgumentException($"Repository '{repo}' must contain a namespace and project name.", nameof(repo));
            return normalized;
        }

        public static bool LooksLikePrerelease(string? tag)
        {
            if (string.IsNullOrWhiteSpace(tag)) return false;
            return PrereleaseHintRegex.IsMatch(tag);
        }

        public static string ShortSha(string? sha)
        {
            if (string.IsNullOrWhiteSpace(sha)) return string.Empty;
            var trimmed = sha!.Trim();
            return trimmed.Length <= 7 ? trimmed : trimmed.Substring(0, 7);
        }

        public static DateTimeOffset? ParseDate(JObject obj, params string[] keys)
        {
            return obj.GetDateOrNull(keys);
        }

        public static IReadOnlyList<GitRelease> ApplyChannel(IEnumerable<GitRelease> releases, GitChannel channel)
        {
            var all = releases.Where(release => !string.IsNullOrWhiteSpace(release.Tag)).ToList();
            IEnumerable<GitRelease> selected;
            switch (channel)
            {
                case GitChannel.Latest:
                    var latest = all
                        .Where(release => !release.Draft && !release.Prerelease)
                        .OrderByDescending(release => release.PublishedAt ?? DateTimeOffset.MinValue)
                        .FirstOrDefault();
                    if (latest == null)
                    {
                        latest = all.Where(release => !release.Draft)
                            .OrderByDescending(release => release.PublishedAt ?? DateTimeOffset.MinValue)
                            .FirstOrDefault();
                    }
                    selected = latest == null ? Enumerable.Empty<GitRelease>() : new[] { latest };
                    break;
                case GitChannel.Stable:
                    selected = all.Where(release => !release.Draft && !release.Prerelease);
                    break;
                case GitChannel.Preview:
                    selected = all.Where(release => !release.Draft && release.Prerelease);
                    break;
                case GitChannel.Newest:
                    selected = all.Where(release => !release.Draft);
                    break;
                default:
                    throw new ArgumentOutOfRangeException(nameof(channel), channel, "Unsupported git release channel.");
            }

            return selected
                .OrderByDescending(release => release.PublishedAt ?? DateTimeOffset.MinValue)
                .ToList();
        }

        public static IReadOnlyList<GitCommit> MergeCommits(IEnumerable<GitCommit> commits)
        {
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var result = new List<GitCommit>();
            foreach (var commit in commits)
            {
                if (string.IsNullOrWhiteSpace(commit.Sha)) continue;
                if (!seen.Add(commit.Sha)) continue;
                result.Add(commit);
            }
            return result
                .OrderByDescending(commit => commit.Date)
                .ThenBy(commit => commit.Sha, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }
    }
}
