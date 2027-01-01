#nullable enable
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;

namespace Abyss.Checkver.Sources
{
    public sealed class InstallerSource
    {
        private readonly HttpFetcher _fetcher;

        public InstallerSource(HttpFetcher fetcher)
        {
            ArgumentNullException.ThrowIfNull(fetcher);
            _fetcher = fetcher;
        }

        public async Task<SourceResult> FetchAsync(JObject config, CancellationToken cancellationToken = default)
        {
            ArgumentNullException.ThrowIfNull(config);
            foreach (var property in config.Properties)
            {
                if (!string.Equals(property.Key, "type", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(property.Key, "url", StringComparison.OrdinalIgnoreCase))
                {
                    throw new CheckverException($"Unsupported installer source field '{property.Key}'.");
                }
            }
            var url = config.GetStringOrNull("url");
            if (string.IsNullOrWhiteSpace(url) || !Uri.TryCreate(url, UriKind.Absolute, out var uri) ||
                (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps))
            {
                throw new CheckverException("source.url must be a fixed absolute HTTP(S) URL for installer source.");
            }
            if (url!.Contains("{{", StringComparison.Ordinal)) throw new CheckverException("installer source url must not contain template variables.");

            var downloadUrl = url!.Split('#')[0];
            var tempFile = Path.Combine(Path.GetTempPath(), "abyss-checkver-" + Guid.NewGuid().ToString("N") + ".exe");
            var tiers = new long?[] { 512 * 1024, 2 * 1024 * 1024, 5 * 1024 * 1024, 20 * 1024 * 1024, null };
            try
            {
                string? fileVersion = null;
                string? productVersion = null;
                string? lastError = null;
                foreach (var tier in tiers)
                {
                    try
                    {
                        var options = new HttpFetchOptions();
                        if (tier.HasValue) options.Headers["Range"] = $"bytes=0-{tier.Value - 1}";
                        var bytes = await _fetcher.GetBytesAsync(downloadUrl, options, cancellationToken).ConfigureAwait(false);
                        await File.WriteAllBytesAsync(tempFile, bytes, cancellationToken).ConfigureAwait(false);
                        string? fv = null;
                        string? pv = null;
                        try
                        {
                            var info = FileVersionInfo.GetVersionInfo(tempFile);
                            fv = string.IsNullOrWhiteSpace(info.FileVersion) ? null : VersionHelper.Normalize(info.FileVersion);
                            pv = string.IsNullOrWhiteSpace(info.ProductVersion) ? null : VersionHelper.Normalize(info.ProductVersion);
                        }
                        catch (Exception)
                        {
                        }
                        if (fv == null && pv == null)
                        {
                            var pe = PeVersionInfo.Read(bytes);
                            if (pe != null)
                            {
                                fv = string.IsNullOrWhiteSpace(pe.FileVersion) ? null : VersionHelper.Normalize(pe.FileVersion);
                                pv = string.IsNullOrWhiteSpace(pe.ProductVersion) ? null : VersionHelper.Normalize(pe.ProductVersion);
                            }
                        }
                        if (string.IsNullOrWhiteSpace(fv) && string.IsNullOrWhiteSpace(pv))
                        {
                            lastError = "The downloaded file does not contain PE version information.";
                            continue;
                        }
                        fileVersion = fv;
                        productVersion = pv;
                        break;
                    }
                    catch (OperationCanceledException) { throw; }
                    catch (Exception exception)
                    {
                        lastError = exception.Message;
                        continue;
                    }
                }

                var version = fileVersion ?? productVersion;
                if (string.IsNullOrWhiteSpace(version))
                {
                    throw new CheckverException($"Could not extract a version from the installer file." + (lastError == null ? string.Empty : $" Last error: {lastError}"));
                }

                var data = new JObject();
                data["fileVersion"] = fileVersion == null ? JNull.Instance : new JString(fileVersion);
                data["productVersion"] = productVersion == null ? JNull.Instance : new JString(productVersion);
                var item = new SourceItem { Value = version!, Data = data };
                if (fileVersion != null) item.Variables["installer.fileVersion"] = fileVersion;
                if (productVersion != null) item.Variables["installer.productVersion"] = productVersion;
                var result = new SourceResult();
                result.Items.Add(item);
                return result;
            }
            finally
            {
                try { if (File.Exists(tempFile)) File.Delete(tempFile); } catch { }
            }
        }
    }
}
