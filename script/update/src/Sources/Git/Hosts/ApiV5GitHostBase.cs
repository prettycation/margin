#nullable enable

using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;

namespace Abyss.Checkver.Sources.Git.Hosts
{
    public abstract class ApiV5GitHostBase : GitHostBase
    {
        protected ApiV5GitHostBase(HttpFetcher fetcher, string baseUrl) : base(fetcher)
        {
            BaseUrl = baseUrl.TrimEnd('/');
        }

        protected string BaseUrl { get; }

        protected override void AddAuthentication(HttpFetchOptions options)
        {
            options.Headers["Accept"] = "application/json";
            var token = TokenStore.GetToken(Name);
            if (!string.IsNullOrWhiteSpace(token))
            {
                options.Headers["Authorization"] = "Bearer " + token;
            }
        }

        public override async Task<IReadOnlyList<GitRelease>> GetReleasesAsync(string repo, GitChannel channel, CancellationToken cancellationToken = default)
        {
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            var node = await GetJsonAsync($"{BaseUrl}/repos/{normalizedRepo}/releases?per_page=100", cancellationToken).ConfigureAwait(false);
            var releases = ExtractArray(node, "releases").EnumerateObjects().Select(ParseRelease);
            return GitHostHelpers.ApplyChannel(releases, channel);
        }

        public override async Task<GitRelease> GetReleaseByTagAsync(string repo, string tag, CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(tag)) throw new ArgumentException("Release tag must not be empty.", nameof(tag));
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            try
            {
                var url = $"{BaseUrl}/repos/{normalizedRepo}/releases/tags/{Uri.EscapeDataString(tag)}";
                var node = await GetJsonAsync(url, cancellationToken).ConfigureAwait(false);
                return ParseRelease(node.AsObject($"{Name} release '{tag}'"));
            }
            catch (HttpFetchException exception) when (exception.StatusCode == HttpStatusCode.NotFound)
            {
                var listNode = await GetJsonAsync($"{BaseUrl}/repos/{normalizedRepo}/releases?per_page=100", cancellationToken).ConfigureAwait(false);
                var match = ExtractArray(listNode, "releases").EnumerateObjects()
                    .Select(ParseRelease)
                    .FirstOrDefault(release => string.Equals(release.Tag, tag, StringComparison.Ordinal));
                if (match != null) return match;
                throw new CheckverException($"Release '{tag}' was not found in {Name} repository '{normalizedRepo}'.");
            }
        }

        public override async Task<IReadOnlyList<GitTag>> GetTagsAsync(string repo, CancellationToken cancellationToken = default)
        {
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            var node = await GetJsonAsync($"{BaseUrl}/repos/{normalizedRepo}/tags?per_page=100", cancellationToken).ConfigureAwait(false);
            var result = new List<GitTag>();
            foreach (var item in ExtractArray(node, "tags").EnumerateObjects())
            {
                var name = item.GetStringOrNull("name");
                if (string.IsNullOrWhiteSpace(name)) continue;
                var commit = item["commit"] as JObject;
                result.Add(new GitTag
                {
                    Name = name!,
                    Sha = commit?.GetStringOrNull("sha", "id")
                });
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
                var url = $"{BaseUrl}/repos/{normalizedRepo}/commits?per_page=100";
                if (!string.IsNullOrWhiteSpace(branch)) url += "&sha=" + Uri.EscapeDataString(branch!);
                if (!string.IsNullOrWhiteSpace(path)) url += "&path=" + Uri.EscapeDataString(path!);
                var node = await GetJsonAsync(url, cancellationToken).ConfigureAwait(false);
                foreach (var item in ExtractArray(node, "commits").EnumerateObjects())
                {
                    var commit = ParseCommit(item);
                    if (!string.IsNullOrEmpty(commit.Sha)) all.Add(commit);
                }
            }
            return GitHostHelpers.MergeCommits(all);
        }

        private static JArray ExtractArray(JNode node, string wrapperName)
        {
            if (node is JArray array) return array;
            if (node is JObject obj)
            {
                if (obj[wrapperName] is JArray wrapped) return wrapped;
                if (obj["data"] is JArray data) return data;
                if (obj["items"] is JArray items) return items;
            }
            throw new InvalidOperationException($"Expected JSON array (or '{wrapperName}' wrapper) for {wrapperName}.");
        }

        private static GitRelease ParseRelease(JObject obj)
        {
            var tag = obj.GetStringOrNull("tag_name") ?? string.Empty;
            var release = new GitRelease
            {
                Tag = tag,
                Name = obj.GetStringOrNull("name") ?? tag,
                Draft = obj.GetBoolOrDefault(false, "draft", "is_draft"),
                Prerelease = obj.GetBoolOrDefault(GitHostHelpers.LooksLikePrerelease(tag), "prerelease") || GitHostHelpers.LooksLikePrerelease(tag),
                PublishedAt = obj.GetDateOrNull("published_at", "created_at", "released_at", "release_date")
            };

            AddAssets(release, obj["assets"] as JArray);
            AddAssets(release, obj["attach_files"] as JArray);
            return release;
        }

        private static void AddAssets(GitRelease release, JArray? assets)
        {
            if (assets == null) return;
            foreach (var assetObj in assets.EnumerateObjects())
            {
                var url = assetObj.GetStringOrNull("browser_download_url", "download_url", "direct_asset_url", "url");
                if (string.IsNullOrWhiteSpace(url)) continue;
                release.Assets.Add(new GitAsset
                {
                    Name = assetObj.GetStringOrNull("name", "filename", "file_name") ?? string.Empty,
                    Url = url!,
                    Size = assetObj.GetLongOrNull("size"),
                    Digest = assetObj.GetStringOrNull("digest", "sha256")
                });
            }
        }

        private static GitCommit ParseCommit(JObject obj)
        {
            var sha = obj.GetStringOrNull("sha", "id") ?? string.Empty;
            var commit = obj["commit"] as JObject;
            var authorObj = commit?["author"] as JObject;
            var committerObj = commit?["committer"] as JObject;
            var date = committerObj?.GetDateOrNull("date")
                ?? authorObj?.GetDateOrNull("date")
                ?? obj.GetDateOrNull("created_at", "committed_date", "authored_date")
                ?? DateTimeOffset.MinValue;
            var author = authorObj?.GetStringOrNull("name")
                ?? obj.GetStringOrNull("author_name")
                ?? (obj["author"] as JObject)?.GetStringOrNull("login", "name")
                ?? string.Empty;
            return new GitCommit
            {
                Sha = sha,
                ShortSha = GitHostHelpers.ShortSha(sha),
                Date = date,
                Message = commit?.GetStringOrNull("message") ?? obj.GetStringOrNull("message", "title") ?? string.Empty,
                Author = author
            };
        }
    }
}
