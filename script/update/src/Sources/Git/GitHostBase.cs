#nullable enable

using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;

namespace Abyss.Checkver.Sources.Git
{
    public abstract class GitHostBase : IGitHost
    {
        protected GitHostBase(HttpFetcher fetcher)
        {
            ArgumentNullException.ThrowIfNull(fetcher);
            Fetcher = fetcher;
        }

        protected HttpFetcher Fetcher { get; }

        public abstract string Name { get; }

        public virtual string? BuildReleaseDownloadBase(string repo, string tag)
        {
            return null;
        }

        protected abstract void AddAuthentication(HttpFetchOptions options);

        protected HttpFetchOptions CreateApiOptions()
        {
            var options = new HttpFetchOptions
            {
                HostKey = Name,
                Cache = true
            };
            AddAuthentication(options);
            return options;
        }

        protected async Task<JNode> GetJsonAsync(string url, CancellationToken cancellationToken)
        {
            var text = await Fetcher.GetStringAsync(url, CreateApiOptions(), cancellationToken).ConfigureAwait(false);
            return JsonParser.Parse(text);
        }

        protected void AddBearerToken(HttpFetchOptions options)
        {
            var token = TokenStore.GetToken(Name);
            if (!string.IsNullOrWhiteSpace(token))
            {
                options.Headers["Authorization"] = "Bearer " + token;
            }
        }

        public abstract Task<IReadOnlyList<GitRelease>> GetReleasesAsync(string repo, GitChannel channel, CancellationToken cancellationToken = default);

        public abstract Task<GitRelease> GetReleaseByTagAsync(string repo, string tag, CancellationToken cancellationToken = default);

        public abstract Task<IReadOnlyList<GitTag>> GetTagsAsync(string repo, CancellationToken cancellationToken = default);

        public abstract Task<IReadOnlyList<GitCommit>> GetCommitsAsync(string repo, string? branch, IReadOnlyList<string> paths, CancellationToken cancellationToken = default);
    }
}
