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
    public sealed class GitLabHost : GitHostBase
    {
        private const string ApiBase = "https://gitlab.com/api/v4";

        public GitLabHost(HttpFetcher fetcher) : base(fetcher) { }

        public override string Name => "gitlab";

        protected override void AddAuthentication(HttpFetchOptions options)
        {
            options.Headers["Accept"] = "application/json";
            var token = TokenStore.GetToken(Name);
            if (!string.IsNullOrWhiteSpace(token))
            {
                options.Headers["PRIVATE-TOKEN"] = token!;
            }
        }

        public override async Task<IReadOnlyList<GitRelease>> GetReleasesAsync(string repo, GitChannel channel, CancellationToken cancellationToken = default)
        {
            var project = Uri.EscapeDataString(GitHostHelpers.NormalizeRepo(repo));
            var node = await GetJsonAsync($"{ApiBase}/projects/{project}/releases?per_page=100", cancellationToken).ConfigureAwait(false);
            var releases = node.AsArray("GitLab releases").EnumerateObjects().Select(ParseRelease);
            return GitHostHelpers.ApplyChannel(releases, channel);
        }

        public override async Task<GitRelease> GetReleaseByTagAsync(string repo, string tag, CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(tag)) throw new ArgumentException("Release tag must not be empty.", nameof(tag));
            var project = Uri.EscapeDataString(GitHostHelpers.NormalizeRepo(repo));
            var url = $"{ApiBase}/projects/{project}/releases/{Uri.EscapeDataString(tag)}";
            var node = await GetJsonAsync(url, cancellationToken).ConfigureAwait(false);
            return ParseRelease(node.AsObject($"GitLab release '{tag}'"));
        }

        public override async Task<IReadOnlyList<GitTag>> GetTagsAsync(string repo, CancellationToken cancellationToken = default)
        {
            var project = Uri.EscapeDataString(GitHostHelpers.NormalizeRepo(repo));
            var node = await GetJsonAsync($"{ApiBase}/projects/{project}/repository/tags?per_page=100", cancellationToken).ConfigureAwait(false);
            var result = new List<GitTag>();
            foreach (var item in node.AsArray("GitLab tags").EnumerateObjects())
            {
                var name = item.GetStringOrNull("name");
                if (string.IsNullOrWhiteSpace(name)) continue;
                var commit = item["commit"] as JObject;
                result.Add(new GitTag { Name = name!, Sha = commit?.GetStringOrNull("id") });
            }
            return result;
        }

        public override async Task<IReadOnlyList<GitCommit>> GetCommitsAsync(string repo, string? branch, IReadOnlyList<string> paths, CancellationToken cancellationToken = default)
        {
            var project = Uri.EscapeDataString(GitHostHelpers.NormalizeRepo(repo));
            var all = new List<GitCommit>();
            var requestPaths = paths == null || paths.Count == 0 ? new[] { (string?)null } : paths.Cast<string?>().ToArray();
            foreach (var path in requestPaths)
            {
                var url = $"{ApiBase}/projects/{project}/repository/commits?per_page=100";
                if (!string.IsNullOrWhiteSpace(branch)) url += "&ref_name=" + Uri.EscapeDataString(branch!);
                if (!string.IsNullOrWhiteSpace(path)) url += "&path=" + Uri.EscapeDataString(path!);
                var node = await GetJsonAsync(url, cancellationToken).ConfigureAwait(false);
                foreach (var item in node.AsArray("GitLab commits").EnumerateObjects())
                {
                    var commit = ParseCommit(item);
                    if (!string.IsNullOrEmpty(commit.Sha)) all.Add(commit);
                }
            }
            return GitHostHelpers.MergeCommits(all);
        }

        private static GitRelease ParseRelease(JObject obj)
        {
            var tag = obj.GetStringOrNull("tag_name") ?? string.Empty;
            var upcoming = obj.GetBoolOrDefault(false, "upcoming_release");
            var release = new GitRelease
            {
                Tag = tag,
                Name = obj.GetStringOrNull("name") ?? tag,
                Draft = upcoming,
                Prerelease = GitHostHelpers.LooksLikePrerelease(tag),
                PublishedAt = obj.GetDateOrNull("released_at", "created_at")
            };
            var assetsObj = obj["assets"] as JObject;
            if (assetsObj?["links"] is JArray links)
            {
                foreach (var linkObj in links.EnumerateObjects())
                {
                    var url = linkObj.GetStringOrNull("direct_asset_url", "url");
                    if (string.IsNullOrWhiteSpace(url)) continue;
                    release.Assets.Add(new GitAsset
                    {
                        Name = linkObj.GetStringOrNull("name") ?? string.Empty,
                        Url = url!,
                        Size = linkObj.GetLongOrNull("size"),
                        Digest = linkObj.GetStringOrNull("digest")
                    });
                }
            }
            return release;
        }

        private static GitCommit ParseCommit(JObject obj)
        {
            var sha = obj.GetStringOrNull("id", "sha") ?? string.Empty;
            return new GitCommit
            {
                Sha = sha,
                ShortSha = obj.GetStringOrNull("short_id") ?? GitHostHelpers.ShortSha(sha),
                Date = obj.GetDateOrNull("committed_date", "created_at", "authored_date") ?? DateTimeOffset.MinValue,
                Message = obj.GetStringOrNull("message", "title") ?? string.Empty,
                Author = obj.GetStringOrNull("author_name", "committer_name") ?? string.Empty
            };
        }
    }
}
