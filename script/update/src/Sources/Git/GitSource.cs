#nullable enable

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;

namespace Abyss.Checkver.Sources.Git
{
    public sealed class GitSource
    {
        private static readonly HashSet<string> AllowedFields = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "type", "host", "repo", "mode", "channel", "tag", "branch", "path"
        };

        private readonly IGitHost _host;

        public GitSource(IGitHost host)
        {
            ArgumentNullException.ThrowIfNull(host);
            _host = host;
        }

        public string HostName => _host.Name;

        public static GitSource Create(JObject config, HttpFetcher fetcher)
        {
            ArgumentNullException.ThrowIfNull(config);
            var hostName = RequireString(config, "host");
            return new GitSource(GitHostRegistry.Create(hostName, fetcher));
        }

        public async Task<SourceResult> FetchAsync(JObject config, CancellationToken cancellationToken = default)
        {
            ArgumentNullException.ThrowIfNull(config);
            ValidateFields(config);
            _ = RequireString(config, "host");
            var repo = RequireString(config, "repo");
            var mode = RequireString(config, "mode").ToLowerInvariant();
            switch (mode)
            {
                case "release":
                    return await FetchReleasesAsync(config, repo, cancellationToken).ConfigureAwait(false);
                case "tag":
                    RejectProvided(config, "tag", "channel", "branch", "path");
                    return await FetchTagsAsync(repo, cancellationToken).ConfigureAwait(false);
                case "commit":
                    return await FetchCommitsAsync(config, repo, cancellationToken).ConfigureAwait(false);
                default:
                    throw new CheckverException($"Unsupported git source mode '{mode}'. Supported modes: release, tag, commit.");
            }
        }

        private async Task<SourceResult> FetchReleasesAsync(JObject config, string repo, CancellationToken cancellationToken)
        {
            RejectProvided(config, "branch", "path");
            var channelText = config.GetStringOrNull("channel");
            var tag = config.GetStringOrNull("tag");
            if (!string.IsNullOrWhiteSpace(channelText) && !string.IsNullOrWhiteSpace(tag))
            {
                throw new CheckverException("source.tag cannot be used together with source.channel.");
            }
            if (string.IsNullOrWhiteSpace(channelText) && string.IsNullOrWhiteSpace(tag))
            {
                throw new CheckverException("source.channel or source.tag is required for git release mode.");
            }

            IReadOnlyList<GitRelease> releases;
            if (!string.IsNullOrWhiteSpace(tag))
            {
                var release = await _host.GetReleaseByTagAsync(repo, tag!.Trim(), cancellationToken).ConfigureAwait(false);
                releases = new[] { release };
            }
            else
            {
                var channel = ParseChannel(channelText!);
                releases = await _host.GetReleasesAsync(repo, channel, cancellationToken).ConfigureAwait(false);
            }

            var result = new SourceResult();
            foreach (var release in releases)
            {
                var item = new SourceItem
                {
                    Value = release.Tag,
                    Data = ToData(release)
                };
                item.Variables["git.repo"] = repo;
                item.Variables["git.tag"] = release.Tag;
                var releaseBase = _host.BuildReleaseDownloadBase(repo, release.Tag);
                if (!string.IsNullOrWhiteSpace(releaseBase)) item.Variables["git.releaseBase"] = releaseBase!;
                result.Items.Add(item);
            }
            return result;
        }

        private async Task<SourceResult> FetchTagsAsync(string repo, CancellationToken cancellationToken)
        {
            var tags = await _host.GetTagsAsync(repo, cancellationToken).ConfigureAwait(false);
            var result = new SourceResult();
            foreach (var tag in tags)
            {
                var data = new JObject();
                data["tag"] = new JString(tag.Name);
                data["sha"] = string.IsNullOrWhiteSpace(tag.Sha) ? JNull.Instance : new JString(tag.Sha!);
                var item = new SourceItem
                {
                    Value = tag.Name,
                    Data = data
                };
                item.Variables["git.repo"] = repo;
                item.Variables["git.tag"] = tag.Name;
                if (!string.IsNullOrWhiteSpace(tag.Sha)) item.Variables["git.sha"] = tag.Sha!;
                result.Items.Add(item);
            }
            return result;
        }

        private async Task<SourceResult> FetchCommitsAsync(JObject config, string repo, CancellationToken cancellationToken)
        {
            RejectProvided(config, "channel", "tag");
            var branch = config.GetStringOrNull("branch");
            if (branch != null && string.IsNullOrWhiteSpace(branch)) throw new CheckverException("source.branch must not be empty.");
            var paths = ParsePaths(config["path"]);
            var commits = await _host.GetCommitsAsync(repo, branch, paths, cancellationToken).ConfigureAwait(false);
            var result = new SourceResult();
            foreach (var commit in commits)
            {
                var dateText = FormatVersionDate(commit.Date);
                var data = new JObject();
                data["sha"] = new JString(commit.Sha);
                data["shortSha"] = new JString(commit.ShortSha);
                data["date"] = new JString(dateText);
                data["timestamp"] = new JNumber(commit.Date.ToUnixTimeSeconds().ToString(CultureInfo.InvariantCulture));
                data["message"] = new JString(commit.Message);
                data["author"] = new JString(commit.Author);

                var item = new SourceItem
                {
                    Value = dateText,
                    Data = data
                };
                item.Variables["git.repo"] = repo;
                item.Variables["git.sha"] = commit.Sha;
                item.Variables["git.shortSha"] = commit.ShortSha;
                item.Variables["git.date"] = dateText;
                item.Variables["git.timestamp"] = commit.Date.ToUnixTimeSeconds().ToString(CultureInfo.InvariantCulture);
                if (!string.IsNullOrWhiteSpace(branch)) item.Variables["git.branch"] = branch!.Trim();
                result.Items.Add(item);
            }
            return result;
        }

        private static JNode ToData(GitRelease release)
        {
            var data = new JObject();
            data["tag"] = new JString(release.Tag);
            data["name"] = new JString(release.Name);
            data["body"] = new JString(release.Body);
            data["draft"] = new JBool(release.Draft);
            data["prerelease"] = new JBool(release.Prerelease);
            data["publishedAt"] = release.PublishedAt.HasValue
                ? new JString(FormatDataDate(release.PublishedAt.Value))
                : JNull.Instance;

            var assets = new JArray();
            foreach (var asset in release.Assets)
            {
                var assetObj = new JObject();
                assetObj["name"] = new JString(asset.Name);
                assetObj["url"] = new JString(asset.Url);
                assetObj["size"] = asset.Size.HasValue
                    ? new JNumber(asset.Size.Value.ToString(CultureInfo.InvariantCulture))
                    : JNull.Instance;
                assetObj["digest"] = string.IsNullOrWhiteSpace(asset.Digest)
                    ? JNull.Instance
                    : new JString(asset.Digest!);
                assetObj["updatedAt"] = asset.UpdatedAt.HasValue
                    ? new JString(FormatDataDate(asset.UpdatedAt.Value))
                    : JNull.Instance;
                assets.Add(assetObj);
            }
            data["assets"] = assets;
            return data;
        }

        private static string FormatVersionDate(DateTimeOffset date)
        {
            return date.ToUniversalTime().ToString("yyyy.MM.dd.HHmmss", CultureInfo.InvariantCulture);
        }

        private static string FormatDataDate(DateTimeOffset date)
        {
            return date.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);
        }

        private static GitChannel ParseChannel(string channel)
        {
            switch (channel.Trim().ToLowerInvariant())
            {
                case "latest": return GitChannel.Latest;
                case "stable": return GitChannel.Stable;
                case "preview": return GitChannel.Preview;
                case "newest": return GitChannel.Newest;
                default: throw new CheckverException($"Unsupported git release channel '{channel}'. Supported channels: latest, stable, preview, newest.");
            }
        }

        private static IReadOnlyList<string> ParsePaths(JNode? node)
        {
            if (node == null || node is JNull) return Array.Empty<string>();
            if (node is JString text)
            {
                return new[] { RequireNonEmptyPath(text.Value) };
            }
            if (node is JArray array)
            {
                var paths = new List<string>();
                foreach (var item in array.Items)
                {
                    if (item is not JString pathText)
                    {
                        throw new CheckverException("source.path array items must be strings.");
                    }
                    paths.Add(RequireNonEmptyPath(pathText.Value));
                }
                return paths;
            }
            throw new CheckverException("source.path must be a string or an array of strings.");
        }

        private static string RequireNonEmptyPath(string? value)
        {
            if (string.IsNullOrWhiteSpace(value)) throw new CheckverException("source.path entries must not be empty.");
            return value!.Trim();
        }

        private static void ValidateFields(JObject config)
        {
            foreach (var property in config.Properties)
            {
                if (!AllowedFields.Contains(property.Key))
                {
                    throw new CheckverException($"Unsupported git source field '{property.Key}'.");
                }
            }
            var type = config.GetStringOrNull("type");
            if (!string.IsNullOrWhiteSpace(type) && !string.Equals(type, "git", StringComparison.OrdinalIgnoreCase))
            {
                throw new CheckverException($"Invalid source.type '{type}' for git source.");
            }
        }

        private static string RequireString(JObject config, string key)
        {
            var value = config.GetStringOrNull(key);
            if (string.IsNullOrWhiteSpace(value)) throw new CheckverException($"source.{key} is required.");
            return value!.Trim();
        }

        private static void RejectProvided(JObject config, params string[] keys)
        {
            foreach (var key in keys)
            {
                if (config.ContainsKey(key) && !config[key].IsNullOrJsonNull())
                {
                    throw new CheckverException($"source.{key} is not allowed in this git mode.");
                }
            }
        }
    }
}
