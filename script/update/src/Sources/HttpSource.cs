#nullable enable
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;

namespace Abyss.Checkver.Sources
{
    public sealed class HttpSource
    {
        private static readonly HashSet<string> AllowedFields = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "type", "url", "target", "render", "userAgent", "headers"
        };

        private readonly HttpFetcher _fetcher;

        public HttpSource(HttpFetcher fetcher)
        {
            ArgumentNullException.ThrowIfNull(fetcher);
            _fetcher = fetcher;
        }

        public async Task<SourceResult> FetchAsync(JObject config, CancellationToken cancellationToken = default)
        {
            ArgumentNullException.ThrowIfNull(config);
            foreach (var property in config.Properties)
            {
                if (!AllowedFields.Contains(property.Key)) throw new CheckverException($"Unsupported http source field '{property.Key}'.");
            }
            var url = config.GetStringOrNull("url");
            if (string.IsNullOrWhiteSpace(url) || !Uri.TryCreate(url, UriKind.Absolute, out var uri) ||
                (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps))
            {
                throw new CheckverException("source.url must be an absolute HTTP(S) URL.");
            }

            var target = (config.GetStringOrNull("target") ?? "body").Trim().ToLowerInvariant();
            if (target != "body" && target != "finalurl")
            {
                throw new CheckverException($"Unsupported http source target '{target}'. Supported values: body, finalUrl.");
            }
            var render = config.GetStringOrNull("render");
            if (!string.IsNullOrWhiteSpace(render) && !string.Equals(render!.Trim(), "browser", StringComparison.OrdinalIgnoreCase))
            {
                throw new CheckverException($"Unsupported http source render mode '{render}'.");
            }

            var headers = ReadHeaders(config);
            string text;
            string? finalUrl = null;
            if (!string.IsNullOrWhiteSpace(render))
            {
                if (target == "finalurl") throw new CheckverException("http source render=browser and target=finalUrl cannot be combined.");
                if (headers.Count > 0) throw new CheckverException("http source headers cannot be used with render=browser.");
                text = await RenderWithBrowserAsync(url!, config.GetStringOrNull("userAgent"), cancellationToken).ConfigureAwait(false);
            }
            else if (target == "finalurl")
            {
                var options = new HttpFetchOptions
                {
                    HostKey = null,
                    Cache = false,
                    UserAgent = config.GetStringOrNull("userAgent")
                };
                foreach (var header in headers) options.Headers[header.Key] = header.Value;
                finalUrl = await _fetcher.GetFinalUrlAsync(url!, options, cancellationToken).ConfigureAwait(false);
                text = finalUrl;
            }
            else
            {
                var options = new HttpFetchOptions
                {
                    HostKey = null,
                    Cache = false,
                    UserAgent = config.GetStringOrNull("userAgent")
                };
                foreach (var header in headers) options.Headers[header.Key] = header.Value;
                var response = await _fetcher.GetTextResponseAsync(url!, options, cancellationToken).ConfigureAwait(false);
                text = response.Text;
                finalUrl = response.FinalUrl;
            }

            var value = target == "finalurl" ? (finalUrl ?? url!) : text;
            var result = new SourceResult();
            result.Items.Add(new SourceItem
            {
                Value = value,
                Kind = SourceItemKind.Document,
                Data = null
            });
            return result;
        }

        private static Dictionary<string, string> ReadHeaders(JObject config)
        {
            var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var node = config["headers"];
            if (node == null || node is JNull) return headers;
            if (node is not JObject obj) throw new CheckverException("source.headers must be an object.");
            foreach (var property in obj.Properties)
            {
                if (string.IsNullOrWhiteSpace(property.Key)) throw new CheckverException("source.headers contains an empty header name.");
                if (property.Value is not JString value) throw new CheckverException($"source.headers.{property.Key} must be a string.");
                headers[property.Key] = value.Value;
            }
            return headers;
        }

        private static async Task<string> RenderWithBrowserAsync(string url, string? userAgent, CancellationToken cancellationToken)
        {
            var candidates = new List<string>();
            if (OperatingSystem.IsWindows())
            {
                candidates.Add("msedge.exe");
                candidates.Add(@"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe");
                candidates.Add(@"C:\Program Files\Microsoft\Edge\Application\msedge.exe");
                candidates.Add("chrome.exe");
            }
            else
            {
                candidates.Add("msedge");
                candidates.Add("chromium");
                candidates.Add("chromium-browser");
                candidates.Add("google-chrome");
            }

            string? executable = null;
            foreach (var candidate in candidates)
            {
                if (System.IO.Path.IsPathRooted(candidate))
                {
                    if (System.IO.File.Exists(candidate)) { executable = candidate; break; }
                }
                else
                {
                    var found = FindOnPath(candidate);
                    if (found != null) { executable = found; break; }
                }
            }
            if (executable == null) throw new CheckverException("Browser rendering requires Microsoft Edge or Chromium to be installed.");

            var psi = new ProcessStartInfo(executable)
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true
            };
            psi.ArgumentList.Add("--headless=new");
            psi.ArgumentList.Add("--disable-gpu");
            psi.ArgumentList.Add("--dump-dom");
            psi.ArgumentList.Add("--no-sandbox");
            psi.ArgumentList.Add("--virtual-time-budget=10000");
            if (!string.IsNullOrWhiteSpace(userAgent))
            {
                psi.ArgumentList.Add("--user-agent=" + userAgent);
            }
            psi.ArgumentList.Add(url);

            using var process = new Process { StartInfo = psi };
            if (!process.Start()) throw new CheckverException("Failed to start browser process for dynamic page rendering.");
            var stdoutTask = process.StandardOutput.ReadToEndAsync();
            var stderrTask = process.StandardError.ReadToEndAsync();
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(45));
            try
            {
                await process.WaitForExitAsync(timeoutCts.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
            {
                try { process.Kill(entireProcessTree: true); } catch { }
                throw new CheckverException("Browser rendering timed out.");
            }
            var stdout = await stdoutTask.ConfigureAwait(false);
            var stderr = await stderrTask.ConfigureAwait(false);
            if (process.ExitCode != 0 && string.IsNullOrWhiteSpace(stdout))
            {
                throw new CheckverException($"Browser rendering failed (exit {process.ExitCode}): {stderr.Trim()}");
            }
            return stdout;
        }

        private static string? FindOnPath(string name)
        {
            var path = Environment.GetEnvironmentVariable("PATH");
            if (string.IsNullOrEmpty(path)) return null;
            foreach (var directory in path.Split(System.IO.Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
            {
                try
                {
                    var candidate = System.IO.Path.Combine(directory, name);
                    if (System.IO.File.Exists(candidate)) return candidate;
                }
                catch { }
            }
            return null;
        }
    }
}
