#nullable enable

using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Core;

namespace Abyss.Checkver.Net
{
    public sealed class HttpFetchOptions
    {
        public Dictionary<string, string> Headers { get; } = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public bool Cache { get; set; }
        public string? CacheKey { get; set; }
        public string? HostKey { get; set; }
        public string? UserAgent { get; set; }
    }

    public sealed class HttpTextResponse
    {
        public HttpTextResponse(string text, string finalUrl, HttpStatusCode statusCode)
        {
            Text = text;
            FinalUrl = finalUrl;
            StatusCode = statusCode;
        }

        public string Text { get; }
        public string FinalUrl { get; }
        public HttpStatusCode StatusCode { get; }
    }

    public sealed class HttpBytesResponse
    {
        public HttpBytesResponse(byte[] bytes, string finalUrl, string? contentType, HttpStatusCode statusCode)
        {
            Bytes = bytes;
            FinalUrl = finalUrl;
            ContentType = contentType;
            StatusCode = statusCode;
        }

        public byte[] Bytes { get; }
        public string FinalUrl { get; }
        public string? ContentType { get; }
        public HttpStatusCode StatusCode { get; }
    }

    public sealed class HttpFetcher : IDisposable
    {
        private readonly HttpClient _client;
        private readonly SemaphoreSlim _globalSemaphore;
        private readonly int _hostMaxConcurrency;
        private readonly int _timeoutSeconds;
        private readonly int _maxRetries;
        private readonly ConcurrentDictionary<string, string> _textCache = new ConcurrentDictionary<string, string>(StringComparer.Ordinal);
        private readonly ConcurrentDictionary<string, SemaphoreSlim> _hostSemaphores = new ConcurrentDictionary<string, SemaphoreSlim>(StringComparer.OrdinalIgnoreCase);
        private readonly ConcurrentDictionary<string, HostRateLimitState> _rateLimits = new ConcurrentDictionary<string, HostRateLimitState>(StringComparer.OrdinalIgnoreCase);

        public HttpFetcher(
            int maxConcurrency = 100,
            int timeoutSeconds = 30,
            int maxRetries = 2,
            HttpMessageHandler? handler = null,
            int hostMaxConcurrency = 8)
        {
            if (maxConcurrency < 1) throw new ArgumentOutOfRangeException(nameof(maxConcurrency));
            if (timeoutSeconds < 1) throw new ArgumentOutOfRangeException(nameof(timeoutSeconds));
            if (maxRetries < 0) throw new ArgumentOutOfRangeException(nameof(maxRetries));
            if (hostMaxConcurrency < 1) throw new ArgumentOutOfRangeException(nameof(hostMaxConcurrency));

            _hostMaxConcurrency = hostMaxConcurrency;
            _timeoutSeconds = timeoutSeconds;
            _maxRetries = maxRetries;
            _globalSemaphore = new SemaphoreSlim(maxConcurrency, maxConcurrency);

            var messageHandler = handler ?? new SocketsHttpHandler
            {
                AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate | DecompressionMethods.Brotli,
                AllowAutoRedirect = false,
                PooledConnectionLifetime = TimeSpan.FromMinutes(5)
            };
            _client = new HttpClient(messageHandler, disposeHandler: handler == null)
            {
                Timeout = Timeout.InfiniteTimeSpan
            };
            _client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "Abyss-Checkver/1.0 (+https://abyss.abgox.com)");
        }

        public async Task<string> GetStringAsync(string url, HttpFetchOptions? options = null, CancellationToken cancellationToken = default)
        {
            var response = await GetTextResponseAsync(url, options, cancellationToken).ConfigureAwait(false);
            return response.Text;
        }

        public async Task<HttpTextResponse> GetTextResponseAsync(string url, HttpFetchOptions? options = null, CancellationToken cancellationToken = default)
        {
            options ??= new HttpFetchOptions();
            if (options.Cache)
            {
                var key = options.CacheKey ?? BuildCacheKey(options.HostKey, url);
                if (_textCache.TryGetValue(key, out var cached))
                {
                    return new HttpTextResponse(cached, url, HttpStatusCode.OK);
                }
            }

            var result = await SendWithRetriesAsync(url, options, cancellationToken).ConfigureAwait(false);
            if (options.Cache)
            {
                var key = options.CacheKey ?? BuildCacheKey(options.HostKey, url);
                _textCache[key] = result.Text;
            }
            return result;
        }

        public async Task<string> GetFinalUrlAsync(string url, HttpFetchOptions? options = null, CancellationToken cancellationToken = default)
        {
            options ??= new HttpFetchOptions();
            await _globalSemaphore.WaitAsync(cancellationToken).ConfigureAwait(false);
            var hostSemaphore = await AcquireHostAsync(options.HostKey, cancellationToken).ConfigureAwait(false);
            try
            {
                ThrowIfRateLimited(options.HostKey, url);
                using var timeoutCts = CreateTimeoutToken(cancellationToken);
                try
                {
                    using var response = await SendWithRedirectsAsync(HttpMethod.Get, url, options, HttpCompletionOption.ResponseHeadersRead, timeoutCts.Token).ConfigureAwait(false);
                    UpdateRateLimitState(options.HostKey, url, response, null);
                    if (!response.IsSuccessStatusCode)
                    {
                        ThrowIfRateLimitResponse(options.HostKey, url, response, null);
                        throw new HttpFetchException(url, response.StatusCode);
                    }
                    return response.RequestMessage?.RequestUri?.AbsoluteUri ?? url;
                }
                catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
                {
                    throw new HttpFetchException(url, $"request timed out after {_timeoutSeconds}s.");
                }
                catch (HttpRequestException exception)
                {
                    throw new HttpFetchException(url, exception.Message, exception);
                }
            }
            finally
            {
                hostSemaphore?.Release();
                _globalSemaphore.Release();
            }
        }

        public async Task<byte[]> GetBytesAsync(string url, HttpFetchOptions? options = null, CancellationToken cancellationToken = default)
        {
            var response = await GetBytesResponseAsync(url, options, cancellationToken).ConfigureAwait(false);
            return response.Bytes;
        }

        public async Task<HttpBytesResponse> GetBytesResponseAsync(string url, HttpFetchOptions? options = null, CancellationToken cancellationToken = default)
        {
            options ??= new HttpFetchOptions();
            await _globalSemaphore.WaitAsync(cancellationToken).ConfigureAwait(false);
            var hostSemaphore = await AcquireHostAsync(options.HostKey, cancellationToken).ConfigureAwait(false);
            try
            {
                ThrowIfRateLimited(options.HostKey, url);
                using var timeoutCts = CreateTimeoutToken(cancellationToken);
                try
                {
                    using var response = await SendWithRedirectsAsync(HttpMethod.Get, url, options, HttpCompletionOption.ResponseHeadersRead, timeoutCts.Token).ConfigureAwait(false);
                    UpdateRateLimitState(options.HostKey, url, response, null);
                    if (!response.IsSuccessStatusCode)
                    {
                        var body = await SafeReadBodyAsync(response, timeoutCts.Token).ConfigureAwait(false);
                        ThrowIfRateLimitResponse(options.HostKey, url, response, body);
                        throw new HttpFetchException(url, response.StatusCode, body);
                    }
                    var bytes = await response.Content.ReadAsByteArrayAsync(timeoutCts.Token).ConfigureAwait(false);
                    var finalUrl = response.RequestMessage?.RequestUri?.AbsoluteUri ?? url;
                    var contentType = response.Content.Headers.ContentType?.ToString();
                    return new HttpBytesResponse(bytes, finalUrl, contentType, response.StatusCode);
                }
                catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
                {
                    throw new HttpFetchException(url, $"request timed out after {_timeoutSeconds}s.");
                }
                catch (HttpRequestException exception)
                {
                    throw new HttpFetchException(url, exception.Message, exception);
                }
            }
            finally
            {
                hostSemaphore?.Release();
                _globalSemaphore.Release();
            }
        }

        private async Task<HttpTextResponse> SendWithRetriesAsync(string url, HttpFetchOptions options, CancellationToken cancellationToken)
        {
            Exception? lastException = null;
            for (var attempt = 0; attempt <= _maxRetries; attempt++)
            {
                if (attempt > 0)
                {
                    var delay = TimeSpan.FromMilliseconds(300 * attempt);
                    await Task.Delay(delay, cancellationToken).ConfigureAwait(false);
                }

                await _globalSemaphore.WaitAsync(cancellationToken).ConfigureAwait(false);
                var hostSemaphore = await AcquireHostAsync(options.HostKey, cancellationToken).ConfigureAwait(false);
                try
                {
                    ThrowIfRateLimited(options.HostKey, url);
                    using var timeoutCts = CreateTimeoutToken(cancellationToken);
                    try
                    {
                        using var response = await SendWithRedirectsAsync(HttpMethod.Get, url, options, HttpCompletionOption.ResponseContentRead, timeoutCts.Token).ConfigureAwait(false);
                        var text = await response.Content.ReadAsStringAsync(timeoutCts.Token).ConfigureAwait(false);
                        UpdateRateLimitState(options.HostKey, url, response, text);
                        if (response.IsSuccessStatusCode)
                        {
                            var finalUrl = response.RequestMessage?.RequestUri?.AbsoluteUri ?? url;
                            return new HttpTextResponse(text, finalUrl, response.StatusCode);
                        }

                        ThrowIfRateLimitResponse(options.HostKey, url, response, text);

                        var status = response.StatusCode;
                        var retryable = (int)status >= 500;
                        var exception = new HttpFetchException(url, status, text);
                        if (!retryable || attempt == _maxRetries)
                        {
                            throw exception;
                        }
                        lastException = exception;
                    }
                    catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
                    {
                        var exception = new HttpFetchException(url, $"request timed out after {_timeoutSeconds}s.");
                        if (attempt == _maxRetries) throw exception;
                        lastException = exception;
                    }
                    catch (HttpRequestException exception)
                    {
                        if (attempt == _maxRetries) throw new HttpFetchException(url, exception.Message, exception);
                        lastException = exception;
                    }
                    finally
                    {
                    }
                }
                finally
                {
                    hostSemaphore?.Release();
                    _globalSemaphore.Release();
                }
            }

            throw new HttpFetchException(url, lastException?.Message ?? "unknown error", lastException);
        }

        private async Task<SemaphoreSlim?> AcquireHostAsync(string? hostKey, CancellationToken cancellationToken)
        {
            if (string.IsNullOrWhiteSpace(hostKey)) return null;
            var semaphore = _hostSemaphores.GetOrAdd(hostKey!, _ => new SemaphoreSlim(_hostMaxConcurrency, _hostMaxConcurrency));
            await semaphore.WaitAsync(cancellationToken).ConfigureAwait(false);
            return semaphore;
        }

        private void ThrowIfRateLimited(string? hostKey, string url)
        {
            if (string.IsNullOrWhiteSpace(hostKey)) return;
            if (!_rateLimits.TryGetValue(hostKey!, out var state)) return;
            if (state.BlockedUntil.HasValue && state.BlockedUntil.Value > DateTimeOffset.UtcNow)
            {
                var detail = state.Remaining.HasValue
                    ? $"remaining={state.Remaining.Value}, reset at {state.ResetAt?.ToString("O", CultureInfo.InvariantCulture) ?? "unknown"}"
                    : $"blocked until {state.BlockedUntil.Value.ToString("O", CultureInfo.InvariantCulture)}";
                throw new RateLimitExceededException(hostKey!, url, detail, state.ResetAt, state.BlockedUntil.Value - DateTimeOffset.UtcNow);
            }
        }

        private void UpdateRateLimitState(string? hostKey, string url, HttpResponseMessage response, string? body)
        {
            if (string.IsNullOrWhiteSpace(hostKey)) return;
            var headers = new ResponseHeaders(response);
            int? remaining = null;
            if (TryGetFirstInt(headers, "x-ratelimit-remaining", out var remainingValue) ||
                TryGetFirstInt(headers, "ratelimit-remaining", out remainingValue))
            {
                remaining = remainingValue;
            }

            DateTimeOffset? resetAt = null;
            if (TryGetFirstLong(headers, "x-ratelimit-reset", out var resetUnix) && resetUnix > 0)
            {
                resetAt = DateTimeOffset.FromUnixTimeSeconds(resetUnix);
            }
            else if (TryGetFirstLong(headers, "ratelimit-reset", out resetUnix) && resetUnix > 0)
            {
                resetAt = DateTimeOffset.FromUnixTimeSeconds(resetUnix);
            }

            TimeSpan? retryAfter = null;
            if (headers.TryGetFirst("retry-after", out var retryValue) && !string.IsNullOrWhiteSpace(retryValue))
            {
                if (long.TryParse(retryValue, NumberStyles.Integer, CultureInfo.InvariantCulture, out var seconds) && seconds > 0)
                {
                    retryAfter = TimeSpan.FromSeconds(seconds);
                }
                else if (DateTimeOffset.TryParse(retryValue, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var retryDate))
                {
                    var delta = retryDate - DateTimeOffset.UtcNow;
                    if (delta > TimeSpan.Zero) retryAfter = delta;
                }
            }

            var now = DateTimeOffset.UtcNow;
            var state = _rateLimits.GetOrAdd(hostKey!, _ => new HostRateLimitState());
            if (remaining.HasValue) state.Remaining = remaining.Value;
            if (resetAt.HasValue) state.ResetAt = resetAt;
            if (retryAfter.HasValue)
            {
                var blockedUntil = now + retryAfter.Value;
                if (!state.BlockedUntil.HasValue || blockedUntil > state.BlockedUntil.Value)
                {
                    state.BlockedUntil = blockedUntil;
                }
            }
            if (remaining.HasValue && remaining.Value <= 0 && resetAt.HasValue && resetAt.Value > now)
            {
                state.BlockedUntil = resetAt.Value;
            }

            // Some hosts signal a rate-limit status without useful rate headers.
            if (response.StatusCode == HttpStatusCode.TooManyRequests || (response.StatusCode == HttpStatusCode.Forbidden && LooksLikeRateLimitBody(body)))
            {
                ThrowIfRateLimitResponse(hostKey, url, response, body);
            }
        }

        private void ThrowIfRateLimitResponse(string? hostKey, string url, HttpResponseMessage response, string? body)
        {
            if (string.IsNullOrWhiteSpace(hostKey)) return;
            _rateLimits.TryGetValue(hostKey!, out var state);
            var isRateLimited =
                response.StatusCode == HttpStatusCode.TooManyRequests ||
                (response.StatusCode == HttpStatusCode.Forbidden && ((state != null && state.Remaining == 0) || LooksLikeRateLimitBody(body))) ||
                (response.StatusCode == HttpStatusCode.Forbidden && response.Headers.RetryAfter != null);
            if (!isRateLimited) return;

            var resetAt = state?.ResetAt;
            var blockedUntil = state?.BlockedUntil;
            var detail = state != null && state.Remaining.HasValue
                ? $"remaining={state.Remaining.Value}, reset at {resetAt?.ToString("O", CultureInfo.InvariantCulture) ?? "unknown"}"
                : $"HTTP {(int)response.StatusCode}; configure the host token or retry after {blockedUntil?.ToString("O", CultureInfo.InvariantCulture) ?? "reset"}";
            throw new RateLimitExceededException(hostKey!, url, detail, resetAt, blockedUntil.HasValue ? blockedUntil.Value - DateTimeOffset.UtcNow : (TimeSpan?)null);
        }

        private static bool LooksLikeRateLimitBody(string? body)
        {
            if (string.IsNullOrWhiteSpace(body)) return false;
            return body!.IndexOf("rate limit", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   body.IndexOf("rate_limit", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   body.IndexOf("too many requests", StringComparison.OrdinalIgnoreCase) >= 0;
        }

        private static bool TryGetFirstInt(ResponseHeaders headers, string name, out int value)
        {
            if (headers.TryGetFirst(name, out var text) && int.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out value))
            {
                return true;
            }
            value = 0;
            return false;
        }

        private static bool TryGetFirstLong(ResponseHeaders headers, string name, out long value)
        {
            if (headers.TryGetFirst(name, out var text) && long.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out value))
            {
                return true;
            }
            value = 0;
            return false;
        }

        private static string BuildCacheKey(string? hostKey, string url)
        {
            return string.IsNullOrWhiteSpace(hostKey) ? url : hostKey + "|" + url;
        }

        private async Task<HttpResponseMessage> SendWithRedirectsAsync(
            HttpMethod method,
            string url,
            HttpFetchOptions options,
            HttpCompletionOption completionOption,
            CancellationToken cancellationToken)
        {
            var originalUri = new Uri(url);
            var currentUri = originalUri;
            var includeSensitiveHeaders = true;
            for (var redirects = 0; ; redirects++)
            {
                using var request = BuildRequest(method, currentUri.AbsoluteUri, options, includeSensitiveHeaders);
                var response = await _client.SendAsync(request, completionOption, cancellationToken).ConfigureAwait(false);
                if (!IsRedirectStatus(response.StatusCode) || response.Headers.Location == null)
                {
                    return response;
                }
                if (redirects >= 10)
                {
                    response.Dispose();
                    throw new HttpFetchException(url, "too many redirects.");
                }
                Uri nextUri;
                try
                {
                    nextUri = new Uri(currentUri, response.Headers.Location);
                }
                catch (UriFormatException exception)
                {
                    response.Dispose();
                    throw new HttpFetchException(url, $"invalid redirect location: {exception.Message}", exception);
                }
                response.Dispose();
                if (!string.Equals(nextUri.Scheme, Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(nextUri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
                {
                    throw new HttpFetchException(url, $"unsupported redirect scheme '{nextUri.Scheme}'.");
                }
                includeSensitiveHeaders = includeSensitiveHeaders && SameOrigin(originalUri, nextUri);
                currentUri = nextUri;
            }
        }

        private static bool IsRedirectStatus(HttpStatusCode status)
        {
            return status == HttpStatusCode.MovedPermanently ||
                   status == HttpStatusCode.Found ||
                   status == HttpStatusCode.SeeOther ||
                   status == HttpStatusCode.TemporaryRedirect ||
                   status == HttpStatusCode.PermanentRedirect;
        }

        private static bool SameOrigin(Uri first, Uri second)
        {
            return string.Equals(first.Scheme, second.Scheme, StringComparison.OrdinalIgnoreCase) &&
                   string.Equals(first.Host, second.Host, StringComparison.OrdinalIgnoreCase) &&
                   first.Port == second.Port;
        }

        private HttpRequestMessage BuildRequest(HttpMethod method, string url, HttpFetchOptions options, bool includeSensitiveHeaders = true)
        {
            var request = new HttpRequestMessage(method, url);
            var userAgent = string.IsNullOrWhiteSpace(options.UserAgent)
                ? "Abyss-Checkver/1.0 (+https://abyss.abgox.com)"
                : options.UserAgent;
            request.Headers.TryAddWithoutValidation("User-Agent", userAgent);
            foreach (var header in options.Headers)
            {
                if (header.Key.Equals("User-Agent", StringComparison.OrdinalIgnoreCase)) continue;
                if (!includeSensitiveHeaders &&
                    (header.Key.Equals("Authorization", StringComparison.OrdinalIgnoreCase) ||
                     header.Key.Equals("Proxy-Authorization", StringComparison.OrdinalIgnoreCase) ||
                     header.Key.Equals("Cookie", StringComparison.OrdinalIgnoreCase)))
                {
                    continue;
                }
                request.Headers.TryAddWithoutValidation(header.Key, header.Value);
            }
            return request;
        }

        private CancellationTokenSource CreateTimeoutToken(CancellationToken cancellationToken)
        {
            var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            cts.CancelAfter(TimeSpan.FromSeconds(_timeoutSeconds));
            return cts;
        }

        private static async Task<string> SafeReadBodyAsync(HttpResponseMessage response, CancellationToken cancellationToken)
        {
            try
            {
                return await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
            }
            catch
            {
                return string.Empty;
            }
        }

        public void Dispose()
        {
            _client.Dispose();
            _globalSemaphore.Dispose();
            foreach (var semaphore in _hostSemaphores.Values) semaphore.Dispose();
        }

        private sealed class HostRateLimitState
        {
            public int? Remaining { get; set; }
            public DateTimeOffset? ResetAt { get; set; }
            public DateTimeOffset? BlockedUntil { get; set; }
        }

        private readonly struct ResponseHeaders
        {
            private readonly HttpResponseMessage _response;

            public ResponseHeaders(HttpResponseMessage response)
            {
                _response = response;
            }

            public bool TryGetFirst(string name, out string value)
            {
                if (_response.Headers.TryGetValues(name, out var values))
                {
                    foreach (var item in values)
                    {
                        value = item;
                        return true;
                    }
                }
                if (_response.Content.Headers.TryGetValues(name, out values))
                {
                    foreach (var item in values)
                    {
                        value = item;
                        return true;
                    }
                }
                value = string.Empty;
                return false;
            }
        }
    }
}
