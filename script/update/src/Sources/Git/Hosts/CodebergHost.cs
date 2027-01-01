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
    public sealed class CodebergHost : GitHostBase
    {
        private const string ApiBase = "https://codeberg.org/api/v1";

        public CodebergHost(HttpFetcher fetcher) : base(fetcher) { }

        public override string Name => "codeberg";

        public override string? BuildReleaseDownloadBase(string repo, string tag)
        {
            if (string.IsNullOrWhiteSpace(tag)) return null;
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            return $"https://codeberg.org/{normalizedRepo}/releases/download/{tag.Trim()}";
        }

        protected override void AddAuthentication(HttpFetchOptions options)
        {
            options.Headers["Accept"] = "application/json";
            var token = TokenStore.GetToken(Name);
            if (!string.IsNullOrWhiteSpace(token))
            {
                options.Headers["Authorization"] = "token " + token;
            }
        }

        public override async Task<IReadOnlyList<GitRelease>> GetReleasesAsync(string repo, GitChannel channel, CancellationToken cancellationToken = default)
        {
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            var node = await GetJsonAsync($"{ApiBase}/repos/{normalizedRepo}/releases?limit=50", cancellationToken).ConfigureAwait(false);
            var releases = node.AsArray("Codeberg releases").EnumerateObjects().Select(ParseRelease);
            return GitHostHelpers.ApplyChannel(releases, channel);
        }

        public override async Task<GitRelease> GetReleaseByTagAsync(string repo, string tag, CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(tag)) throw new ArgumentException("Release tag must not be empty.", nameof(tag));
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            try
            {
                var url = $"{ApiBase}/repos/{normalizedRepo}/releases/tags/{Uri.EscapeDataString(tag)}";
                var node = await GetJsonAsync(url, cancellationToken).ConfigureAwait(false);
                return ParseRelease(node.AsObject($"Codeberg release '{tag}'"));
            }
            catch (HttpFetchException exception) when (exception.StatusCode == HttpStatusCode.NotFound)
            {
                var listNode = await GetJsonAsync($"{ApiBase}/repos/{normalizedRepo}/releases?limit=50", cancellationToken).ConfigureAwait(false);
                var match = listNode.AsArray("Codeberg releases").EnumerateObjects()
                    .Select(ParseRelease)
                    .FirstOrDefault(release => string.Equals(release.Tag, tag, StringComparison.Ordinal));
                if (match != null) return match;
                throw new CheckverException($"Release '{tag}' was not found in Codeberg repository '{normalizedRepo}'.");
            }
        }

        public override async Task<IReadOnlyList<GitTag>> GetTagsAsync(string repo, CancellationToken cancellationToken = default)
        {
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            var node = await GetJsonAsync($"{ApiBase}/repos/{normalizedRepo}/tags?limit=50", cancellationToken).ConfigureAwait(false);
            var result = new List<GitTag>();
            foreach (var item in node.AsArray("Codeberg tags").EnumerateObjects())
            {
                var name = item.GetStringOrNull("name");
                if (string.IsNullOrWhiteSpace(name)) continue;
                var commit = item["commit"] as JObject;
                result.Add(new GitTag { Name = name!, Sha = commit?.GetStringOrNull("id", "sha") });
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
                var url = $"{ApiBase}/repos/{normalizedRepo}/commits?limit=50";
                if (!string.IsNullOrWhiteSpace(branch)) url += "&sha=" + Uri.EscapeDataString(branch!);
                if (!string.IsNullOrWhiteSpace(path)) url += "&path=" + Uri.EscapeDataString(path!);
                var node = await GetJsonAsync(url, cancellationToken).ConfigureAwait(false);
                foreach (var item in node.AsArray("Codeberg commits").EnumerateObjects())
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
            var release = new GitRelease
            {
                Tag = tag,
                Name = obj.GetStringOrNull("name") ?? string.Empty,
                Draft = obj.GetBoolOrDefault(false, "draft"),
                Prerelease = obj.GetBoolOrDefault(false, "prerelease"),
                PublishedAt = obj.GetDateOrNull("published_at", "created_at")
            };
            if (obj["assets"] is JArray assets)
            {
                foreach (var assetObj in assets.EnumerateObjects())
                {
                    var url = assetObj.GetStringOrNull("browser_download_url", "download_url", "url");
                    if (string.IsNullOrWhiteSpace(url)) continue;
                    release.Assets.Add(new GitAsset
                    {
                        Name = assetObj.GetStringOrNull("name") ?? string.Empty,
                        Url = url!,
                        Size = assetObj.GetLongOrNull("size"),
                        Digest = assetObj.GetStringOrNull("digest")
                    });
                }
            }
            return release;
        }

        private static GitCommit ParseCommit(JObject obj)
        {
            var sha = obj.GetStringOrNull("sha") ?? string.Empty;
            var commit = obj["commit"] as JObject;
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
                Message = commit?.GetStringOrNull("message") ?? string.Empty,
                Author = author
            };
        }
    }
}
