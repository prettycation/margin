#nullable enable
using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;

namespace Abyss.Checkver.Update
{
    public sealed class HashResolver
    {
        private readonly HttpFetcher _fetcher;

        public HashResolver(HttpFetcher fetcher)
        {
            ArgumentNullException.ThrowIfNull(fetcher);
            _fetcher = fetcher;
        }

        public async Task<string> ResolveAsync(string url, CheckResult result, CancellationToken cancellationToken = default)
        {
            ArgumentNullException.ThrowIfNull(result);
            if (string.IsNullOrWhiteSpace(url)) throw new CheckverException("Cannot compute hash for an empty URL.");
            var originUrl = StripFragment(url);

            foreach (var pair in result.Variables)
            {
                if (!pair.Key.EndsWith(".url", StringComparison.Ordinal)) continue;
                if (!string.Equals(pair.Value, url, StringComparison.Ordinal) &&
                    !string.Equals(StripFragment(pair.Value), originUrl, StringComparison.Ordinal)) continue;
                var hashKey = pair.Key.Substring(0, pair.Key.Length - 4) + ".hash";
                if (result.Variables.TryGetValue(hashKey, out var hash) && IsSha256(hash)) return hash.ToLowerInvariant();
            }

            if (result.SelectedData != null)
            {
                if (result.SelectedData["assets"] is JArray assets)
                {
                    foreach (var assetObj in assets.EnumerateObjects())
                    {
                        var assetUrl = assetObj.GetStringOrNull("url");
                        if (string.IsNullOrWhiteSpace(assetUrl)) continue;
                        if (!string.Equals(assetUrl, url, StringComparison.Ordinal) &&
                            !string.Equals(StripFragment(assetUrl!), originUrl, StringComparison.Ordinal)) continue;
                        var digest = assetObj.GetStringOrNull("digest");
                        var normalized = NormalizeDigest(digest);
                        if (normalized != null) return normalized;
                    }
                }
                if (result.SelectedData["installers"] is JArray installers)
                {
                    foreach (var installerObj in installers.EnumerateObjects())
                    {
                        var installerUrl = installerObj.GetStringOrNull("url");
                        if (string.IsNullOrWhiteSpace(installerUrl)) continue;
                        if (!string.Equals(installerUrl, url, StringComparison.Ordinal) &&
                            !string.Equals(StripFragment(installerUrl!), originUrl, StringComparison.Ordinal)) continue;
                        var sha = installerObj.GetStringOrNull("sha256");
                        if (IsSha256(sha)) return sha!.ToLowerInvariant();
                    }
                }
            }

            HttpBytesResponse response;
            try
            {
                response = await _fetcher.GetBytesResponseAsync(originUrl, new HttpFetchOptions(), cancellationToken).ConfigureAwait(false);
            }
            catch (HttpFetchException exception) when (exception.StatusCode == HttpStatusCode.NotFound || exception.StatusCode == HttpStatusCode.Gone)
            {
                throw new AssetUnavailableException(url, exception.StatusCode);
            }
            catch (HttpFetchException exception)
            {
                throw new CheckverException($"Failed to download '{originUrl}' for hash calculation: {exception.Message}", exception);
            }

            var bytes = response.Bytes;
            ValidateDownloadedBytes(originUrl, bytes, response);
            return Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
        }

        private static readonly HashSet<string> ZipExtensions = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            ".zip", ".nupkg", ".msix", ".appx", ".msixbundle", ".appxbundle"
        };

        private static void ValidateDownloadedBytes(string url, byte[] bytes, HttpBytesResponse response)
        {
            if (bytes == null || bytes.Length == 0)
            {
                throw new CheckverException($"Downloaded file is empty: {DescribeResponse(url, bytes, response)}");
            }

            var extension = GetUrlExtension(url);
            if (LooksLikeHtml(bytes) && extension != ".html" && extension != ".htm")
            {
                throw new CheckverException($"Downloaded content looks like an HTML error page instead of a file: {DescribeResponse(url, bytes, response)}");
            }

            if (ZipExtensions.Contains(extension) && !HasMagic(bytes, 0x50, 0x4B, 0x03, 0x04) && !HasMagic(bytes, 0x50, 0x4B, 0x05, 0x06) && !HasMagic(bytes, 0x50, 0x4B, 0x07, 0x08))
            {
                throw new CheckverException($"Downloaded file is not a valid ZIP archive: {DescribeResponse(url, bytes, response)}");
            }
            if (extension == ".7z" && !HasMagic(bytes, 0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C))
            {
                throw new CheckverException($"Downloaded file is not a valid 7z archive: {DescribeResponse(url, bytes, response)}");
            }
            if ((extension == ".gz" || extension == ".tgz") && !HasMagic(bytes, 0x1F, 0x8B))
            {
                throw new CheckverException($"Downloaded file is not a valid gzip archive: {DescribeResponse(url, bytes, response)}");
            }
            if ((extension == ".bz2" || extension == ".tbz2") && !HasMagic(bytes, 0x42, 0x5A, 0x68))
            {
                throw new CheckverException($"Downloaded file is not a valid bzip2 archive: {DescribeResponse(url, bytes, response)}");
            }
            if (extension == ".xz" && !HasMagic(bytes, 0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00))
            {
                throw new CheckverException($"Downloaded file is not a valid xz archive: {DescribeResponse(url, bytes, response)}");
            }
            if (extension == ".rar" && !HasMagic(bytes, 0x52, 0x61, 0x72, 0x21))
            {
                throw new CheckverException($"Downloaded file is not a valid RAR archive: {DescribeResponse(url, bytes, response)}");
            }
        }

        private static string DescribeResponse(string url, byte[]? bytes, HttpBytesResponse response)
        {
            var length = bytes?.Length ?? 0;
            var hash = bytes != null && bytes.Length > 0
                ? Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant()
                : string.Empty;
            return $"{url} (finalUrl={response.FinalUrl}, status={(int)response.StatusCode}, contentType={response.ContentType ?? "unknown"}, length={length}, sha256={hash})";
        }

        private static string GetUrlExtension(string url)
        {
            try
            {
                var uri = new Uri(url, UriKind.Absolute);
                var extension = System.IO.Path.GetExtension(uri.AbsolutePath);
                return string.IsNullOrWhiteSpace(extension) ? string.Empty : extension.ToLowerInvariant();
            }
            catch
            {
                return string.Empty;
            }
        }

        private static bool LooksLikeHtml(byte[] bytes)
        {
            var index = 0;
            if (bytes.Length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF)
            {
                index = 3;
            }
            while (index < bytes.Length && (bytes[index] == 0x20 || bytes[index] == 0x09 || bytes[index] == 0x0A || bytes[index] == 0x0D))
            {
                index++;
            }
            var length = Math.Min(64, bytes.Length - index);
            if (length <= 0) return false;
            var head = System.Text.Encoding.ASCII.GetString(bytes, index, length).TrimStart().ToLowerInvariant();
            return head.StartsWith("<!doctype html", StringComparison.Ordinal) || head.StartsWith("<html", StringComparison.Ordinal);
        }

        private static bool HasMagic(byte[] bytes, params byte[] magic)
        {
            if (bytes.Length < magic.Length) return false;
            for (var i = 0; i < magic.Length; i++)
            {
                if (bytes[i] != magic[i]) return false;
            }
            return true;
        }

        public static string StripFragment(string url)
        {
            var index = url.IndexOf('#');
            return index >= 0 ? url.Substring(0, index) : url;
        }

        public static bool IsSha256(string? value)
        {
            if (string.IsNullOrWhiteSpace(value)) return false;
            var normalized = NormalizeDigest(value);
            return normalized != null;
        }

        public static string? NormalizeDigest(string? digest)
        {
            if (string.IsNullOrWhiteSpace(digest)) return null;
            var value = digest!.Trim();
            if (value.StartsWith("sha256:", StringComparison.OrdinalIgnoreCase)) value = value.Substring(7);
            value = value.ToLowerInvariant();
            return value.Length == 64 && value.All(c => (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) ? value : null;
        }
    }
}
