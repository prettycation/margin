#nullable enable

using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;
using Abyss.Checkver.Core;
using Abyss.Checkver.Json;
using Abyss.Checkver.Net;
using Abyss.Checkver.Sources.Git;

namespace Abyss.Checkver.Sources
{
    public sealed class PsGallerySource
    {
        private readonly HttpFetcher _fetcher;

        public PsGallerySource(HttpFetcher fetcher)
        {
            ArgumentNullException.ThrowIfNull(fetcher);
            _fetcher = fetcher;
        }

        public static string BuildPackageUrl(string name, string version)
        {
            ArgumentNullException.ThrowIfNull(name);
            ArgumentNullException.ThrowIfNull(version);
            if (string.IsNullOrWhiteSpace(name)) throw new CheckverException("psgallery module name must not be empty.");
            if (string.IsNullOrWhiteSpace(version)) throw new CheckverException("psgallery version must not be empty.");
            return $"https://cdn.powershellgallery.com/packages/{name.Trim().ToLowerInvariant()}.{version.Trim()}.nupkg";
        }

        public async Task<SourceResult> FetchAsync(JObject config, JObject? manifest, CancellationToken cancellationToken = default)
        {
            ArgumentNullException.ThrowIfNull(config);
            foreach (var property in config.Properties)
            {
                if (!string.Equals(property.Key, "type", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(property.Key, "channel", StringComparison.OrdinalIgnoreCase))
                {
                    throw new CheckverException($"Unsupported psgallery source field '{property.Key}'.");
                }
            }

            var channel = (config.GetStringOrNull("channel") ?? string.Empty).Trim().ToLowerInvariant();
            if (channel != "stable" && channel != "preview" && channel != "newest")
            {
                throw new CheckverException($"Unsupported psgallery channel '{channel}'. Supported values: stable, preview, newest.");
            }

            var name = (manifest?["psmodule"] as JObject)?.GetStringOrNull("name");
            if (string.IsNullOrWhiteSpace(name))
            {
                throw new CheckverException("psgallery source requires manifest psmodule.name.");
            }

            var nameEncoded = Uri.EscapeDataString(name!.Trim());
            var url = $"https://www.powershellgallery.com/api/v2/FindPackagesById()?id='{nameEncoded}'";
            var options = new HttpFetchOptions { HostKey = "psgallery", Cache = true, Headers = { ["Accept"] = "application/atom+xml" } };
            var result = new SourceResult();
            var pageCount = 0;
            while (!string.IsNullOrWhiteSpace(url) && pageCount < 50)
            {
                pageCount++;
                var xmlText = await _fetcher.GetStringAsync(url, options, cancellationToken).ConfigureAwait(false);
                var document = new XmlDocument { XmlResolver = null };
                try { document.LoadXml(xmlText); }
                catch (XmlException exception) { throw new CheckverException($"Invalid PowerShell Gallery response for '{name}': {exception.Message}", exception); }

                var entries = document.SelectNodes("//*[local-name()='entry']");
                if (entries != null)
                {
                    foreach (XmlNode entry in entries)
                    {
                        var properties = entry.SelectSingleNode(".//*[local-name()='properties']");
                        var version = properties?.SelectSingleNode("./*[local-name()='Version']")?.InnerText
                                      ?? entry.SelectSingleNode("./*[local-name()='title']")?.InnerText;
                        if (string.IsNullOrWhiteSpace(version)) continue;
                        version = version!.Trim();
                        var prereleaseText = properties?.SelectSingleNode("./*[local-name()='IsPrerelease']")?.InnerText;
                        var isPrerelease = bool.TryParse(prereleaseText, out var parsed)
                            ? parsed
                            : GitHostHelpers.LooksLikePrerelease(version);

                        if (channel == "stable" && isPrerelease) continue;
                        if (channel == "preview" && !isPrerelease) continue;

                        var data = new JObject();
                        data["version"] = new JString(version);
                        data["prerelease"] = new JBool(isPrerelease);
                        var item = new SourceItem { Value = version, Data = data };
                        item.Variables["psgallery.name"] = name!.Trim();
                        item.Variables["psgallery.version"] = version;
                        item.Variables["psgallery.url"] = BuildPackageUrl(name!, version);
                        result.Items.Add(item);
                    }
                }

                string? nextUrl = null;
                var rootElement = document.DocumentElement;
                var links = rootElement?.SelectNodes(".//*[local-name()='link']");
                if (links != null)
                {
                    foreach (XmlNode link in links)
                    {
                        if (link.Attributes?["rel"]?.Value == "next")
                        {
                            var href = link.Attributes?["href"]?.Value;
                            if (!string.IsNullOrWhiteSpace(href)) nextUrl = href;
                        }
                    }
                }
                url = nextUrl;
            }
            return result;
        }
    }
}
