#nullable enable

using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;

namespace Abyss.Checkver.Sources.Git.Hosts
{
    public sealed class GitHubHost : GitHostBase
    {
        private const string ApiBase = "https://api.github.com";

        public GitHubHost(HttpFetcher fetcher) : base(fetcher) { }

        public override string Name => "github";

        public override string? BuildReleaseDownloadBase(string repo, string tag)
        {
            if (string.IsNullOrWhiteSpace(tag)) return null;
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            return $"https://github.com/{normalizedRepo}/releases/download/{tag.Trim()}";
        }

        protected override void AddAuthentication(HttpFetchOptions options)
        {
            options.Headers["Accept"] = "application/vnd.github+json";
            options.Headers["X-GitHub-Api-Version"] = "2022-11-28";
            var token = TokenStore.GetToken(Name);
            if (!string.IsNullOrWhiteSpace(token))
            {
                options.Headers["Authorization"] = "Bearer " + token;
            }
        }

        public override async Task<IReadOnlyList<GitRelease>> GetReleasesAsync(string repo, GitChannel channel, CancellationToken cancellationToken = default)
        {
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            if (channel == GitChannel.Latest)
            {
                var node = await GetJsonAsync($"{ApiBase}/repos/{normalizedRepo}/releases/latest", cancellationToken).ConfigureAwait(false);
                return new[] { ParseRelease(node.AsObject("GitHub latest release")) };
            }

            var releases = new List<GitRelease>();
            for (var page = 1; page <= 10; page++)
            {
                var url = $"{ApiBase}/repos/{normalizedRepo}/releases?per_page=100";
                if (page > 1) url += $"&page={page}";
                var listNode = await GetJsonAsync(url, cancellationToken).ConfigureAwait(false);
                var items = listNode.AsArray("GitHub releases").EnumerateObjects().Select(ParseRelease).ToList();
                releases.AddRange(items);
                if (items.Count < 100) break;
            }
            return GitHostHelpers.ApplyChannel(releases, channel);
        }

        public override async Task<GitRelease> GetReleaseByTagAsync(string repo, string tag, CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(tag)) throw new ArgumentException("Release tag must not be empty.", nameof(tag));
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            var url = $"{ApiBase}/repos/{normalizedRepo}/releases/tags/{Uri.EscapeDataString(tag)}";
            var node = await GetJsonAsync(url, cancellationToken).ConfigureAwait(false);
            return ParseRelease(node.AsObject($"GitHub release '{tag}'"));
        }

        public override async Task<IReadOnlyList<GitTag>> GetTagsAsync(string repo, CancellationToken cancellationToken = default)
        {
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            var node = await GetJsonAsync($"{ApiBase}/repos/{normalizedRepo}/tags?per_page=100", cancellationToken).ConfigureAwait(false);
            var result = new List<GitTag>();
            foreach (var item in node.AsArray("GitHub tags").EnumerateObjects())
            {
                var name = item.GetStringOrNull("name");
                if (string.IsNullOrWhiteSpace(name)) continue;
                var commit = item["commit"] as JObject;
                result.Add(new GitTag { Name = name!, Sha = commit?.GetStringOrNull("sha") });
            }
            return result;
        }

        public override async Task<IReadOnlyList<GitCommit>> GetCommitsAsync(string repo, string? branch, IReadOnlyList<string> paths, CancellationToken cancellationToken = default)
        {
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            var all = new List<GitCommit>();
            var requestPaths = paths == null || paths.Count == 0 ? new[] { (string?)null } : paths.Cast<string?>().ToArray();
            foreach (var path in requestPaths)
            {
                var url = $"{ApiBase}/repos/{normalizedRepo}/commits?per_page=100";
                if (!string.IsNullOrWhiteSpace(branch)) url += "&sha=" + Uri.EscapeDataString(branch!);
                if (!string.IsNullOrWhiteSpace(path)) url += "&path=" + Uri.EscapeDataString(path!);
                var node = await GetJsonAsync(url, cancellationToken).ConfigureAwait(false);
                foreach (var item in node.AsArray("GitHub commits").EnumerateObjects())
                {
                    var commit = ParseCommit(item);
                    if (!string.IsNullOrEmpty(commit.Sha)) all.Add(commit);
                }
            }
            return GitHostHelpers.MergeCommits(all);
        }

        private static GitRelease ParseRelease(JObject obj)
        {
            var release = new GitRelease
            {
                Tag = obj.GetStringOrNull("tag_name") ?? string.Empty,
                Name = obj.GetStringOrNull("name") ?? string.Empty,
                Body = obj.GetStringOrNull("body") ?? string.Empty,
                Draft = obj.GetBoolOrDefault(false, "draft"),
                Prerelease = obj.GetBoolOrDefault(false, "prerelease"),
                PublishedAt = obj.GetDateOrNull("published_at", "created_at")
            };
            if (obj["assets"] is JArray assets)
            {
                foreach (var assetObj in assets.EnumerateObjects())
                {
                    var name = assetObj.GetStringOrNull("name") ?? string.Empty;
                    var url = assetObj.GetStringOrNull("browser_download_url", "url");
                    if (string.IsNullOrWhiteSpace(url)) continue;
                    release.Assets.Add(new GitAsset
                    {
                        Name = name,
                        Url = url!,
                        Size = assetObj.GetLongOrNull("size"),
                        Digest = assetObj.GetStringOrNull("digest"),
                        UpdatedAt = assetObj.GetDateOrNull("updated_at", "created_at")
                    });
                }
            }
            return release;
        }

        private static GitCommit ParseCommit(JObject obj)
        {
            var sha = obj.GetStringOrNull("sha") ?? string.Empty;
            var commit = obj["commit"] as JObject;
            var message = commit?.GetStringOrNull("message") ?? string.Empty;
            var authorObj = commit?["author"] as JObject;
            var committerObj = commit?["committer"] as JObject;
            var date = committerObj?.GetDateOrNull("date") ?? authorObj?.GetDateOrNull("date") ?? DateTimeOffset.MinValue;
            var author = authorObj?.GetStringOrNull("name")
                ?? (obj["author"] as JObject)?.GetStringOrNull("login")
                ?? string.Empty;
            return new GitCommit
            {
                Sha = sha,
                ShortSha = GitHostHelpers.ShortSha(sha),
                Date = date,
                Message = message,
                Author = author
            };
        }
    }
}
