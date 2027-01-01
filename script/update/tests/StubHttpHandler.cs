#nullable enable

using System;
using System.Collections;
using System.Collections.Generic;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace Abyss.Checkver.Tests
{
    public sealed class RequestSnapshot
    {
        public string Url { get; set; } = string.Empty;
        public string Method { get; set; } = string.Empty;
        public Dictionary<string, string> Headers { get; } = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public string? Authorization { get; set; }
        public string? GitHubApiVersion { get; set; }
        public string? PrivateToken { get; set; }
    }

    public sealed class StubHttpHandler : HttpMessageHandler
    {
        private readonly List<Entry> _entries = new List<Entry>();

        public List<RequestSnapshot> Requests { get; } = new List<RequestSnapshot>();

        public void Add(string url, string body, HttpStatusCode status = HttpStatusCode.OK, IDictionary? headers = null)
        {
            _entries.Add(new Entry(url, body, null, status, headers));
        }

        public void AddBytes(string url, byte[] body, HttpStatusCode status = HttpStatusCode.OK, IDictionary? headers = null)
        {
            _entries.Add(new Entry(url, null, body, status, headers));
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var requestUrl = request.RequestUri?.AbsoluteUri ?? string.Empty;
            var snapshot = new RequestSnapshot
            {
                Url = requestUrl,
                Method = request.Method.Method
            };
            foreach (var header in request.Headers)
            {
                snapshot.Headers[header.Key] = string.Join(",", header.Value);
            }
            if (request.Headers.Authorization != null)
            {
                snapshot.Authorization = request.Headers.Authorization.Scheme + " " + request.Headers.Authorization.Parameter;
            }
            if (request.Headers.TryGetValues("X-GitHub-Api-Version", out var apiVersion))
            {
                snapshot.GitHubApiVersion = string.Join(",", apiVersion);
            }
            if (request.Headers.TryGetValues("PRIVATE-TOKEN", out var privateToken))
            {
                snapshot.PrivateToken = string.Join(",", privateToken);
            }
            Requests.Add(snapshot);

            Entry? matched = null;
            foreach (var entry in _entries)
            {
                if (string.Equals(entry.Url, requestUrl, StringComparison.Ordinal))
                {
                    matched = entry;
                    break;
                }
            }
            if (matched == null)
            {
                var notFound = new HttpResponseMessage(HttpStatusCode.NotFound)
                {
                    Content = new StringContent("{\"message\":\"stub route not found\"}", Encoding.UTF8, "application/json"),
                    RequestMessage = request
                };
                return Task.FromResult(notFound);
            }

            var content = matched.BodyBytes != null
                ? (HttpContent)new ByteArrayContent(matched.BodyBytes)
                : new StringContent(matched.Body ?? string.Empty, Encoding.UTF8, "application/json");
            var response = new HttpResponseMessage(matched.Status)
            {
                Content = content,
                RequestMessage = request
            };
            if (matched.Headers != null)
            {
                foreach (DictionaryEntry header in matched.Headers)
                {
                    response.Headers.TryAddWithoutValidation(Convert.ToString(header.Key) ?? string.Empty, Convert.ToString(header.Value));
                }
            }
            return Task.FromResult(response);
        }

        private sealed class Entry
        {
            public Entry(string url, string? body, byte[]? bodyBytes, HttpStatusCode status, IDictionary? headers)
            {
                Url = url;
                Body = body;
                BodyBytes = bodyBytes;
                Status = status;
                Headers = headers;
            }

            public string Url { get; }
            public string? Body { get; }
            public byte[]? BodyBytes { get; }
            public HttpStatusCode Status { get; }
            public IDictionary? Headers { get; }
        }
    }
}
