#nullable enable

using System;
using System.Net;

namespace Abyss.Checkver.Core
{
    public class CheckverException : Exception
    {
        public CheckverException(string message) : base(message) { }
        public CheckverException(string message, Exception innerException) : base(message, innerException) { }
    }

    public sealed class HttpFetchException : CheckverException
    {
        public HttpFetchException(string url, HttpStatusCode statusCode, string? body = null)
            : base($"HTTP request failed ({(int)statusCode}) for '{url}'." + FormatBody(body))
        {
            Url = url;
            StatusCode = statusCode;
        }

        public HttpFetchException(string url, string message, Exception? innerException = null)
            : base($"HTTP request failed for '{url}': {message}", innerException ?? new Exception(message))
        {
            Url = url;
        }

        public string Url { get; }
        public HttpStatusCode StatusCode { get; }

        private static string FormatBody(string? body)
        {
            if (string.IsNullOrWhiteSpace(body)) return string.Empty;
            var trimmed = body!.Trim();
            if (trimmed.StartsWith("<", StringComparison.Ordinal)) return string.Empty;
            var compact = System.Text.RegularExpressions.Regex.Replace(trimmed, @"\s+", " ");
            return $" Response: {Truncate(compact, 300)}";
        }

        private static string Truncate(string value, int maxLength)
        {
            return value.Length <= maxLength ? value : value.Substring(0, maxLength) + "...";
        }
    }

    public sealed class AssetUnavailableException : CheckverException
    {
        public AssetUnavailableException(string url, HttpStatusCode? statusCode = null, string? message = null)
            : base(message ?? $"Asset is unavailable ({(statusCode.HasValue ? ((int)statusCode.Value).ToString() : "404/410")}): {url}")
        {
            Url = url;
            StatusCode = statusCode;
        }

        public string Url { get; }
        public HttpStatusCode? StatusCode { get; }
    }

    public sealed class AllArchitecturesUnavailableException : CheckverException
    {
        public AllArchitecturesUnavailableException(string message) : base(message) { }
    }

    public sealed class ArchitectureUnavailableException : CheckverException
    {
        public ArchitectureUnavailableException(string architecture, string reason) : base($"Architecture '{architecture}' unavailable: {reason}")
        {
            Architecture = architecture;
            Reason = reason;
        }

        public string Architecture { get; }
        public string Reason { get; }
    }

    public sealed class RateLimitExceededException : CheckverException
    {
        public RateLimitExceededException(string host, string url, string detail, DateTimeOffset? resetAt = null, TimeSpan? retryAfter = null)
            : base($"Rate limit exceeded for host '{host}' while requesting '{url}': {detail}")
        {
            Host = host;
            Url = url;
            ResetAt = resetAt;
            RetryAfter = retryAfter;
        }

        public string Host { get; }
        public string Url { get; }
        public DateTimeOffset? ResetAt { get; }
        public TimeSpan? RetryAfter { get; }
    }
}
