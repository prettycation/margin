#nullable enable

using Abyss.Checkver.Net;

namespace Abyss.Checkver.Sources.Git.Hosts
{
    public sealed class AtomGitHost : ApiV5GitHostBase
    {
        public AtomGitHost(HttpFetcher fetcher) : base(fetcher, "https://api.atomgit.com/api/v5") { }

        public override string Name => "atomgit";
    }
}
