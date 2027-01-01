#nullable enable

using Abyss.Checkver.Net;

namespace Abyss.Checkver.Sources.Git.Hosts
{
    public sealed class GiteeHost : ApiV5GitHostBase
    {
        public GiteeHost(HttpFetcher fetcher) : base(fetcher, "https://gitee.com/api/v5") { }

        public override string Name => "gitee";

        public override string? BuildReleaseDownloadBase(string repo, string tag)
        {
            if (string.IsNullOrWhiteSpace(tag)) return null;
            var normalizedRepo = GitHostHelpers.NormalizeRepo(repo);
            return $"https://gitee.com/{normalizedRepo}/releases/download/{tag.Trim()}";
        }
    }
}
