#nullable enable
using System;
using System.Linq;
using Abyss.Checkver.Json;

namespace Abyss.Checkver.Update
{
    public static class ManifestPlaceholders
    {
        public const string PlaceholderUrl = "https://www.rfc-editor.org/rfc/rfc2606.txt";
        public const string PlaceholderHash = "b6869c8984701701bc2e6973b6ffc750d497f845cc1a65a106e9301590a13ab0";

        public static bool IsPlaceholderUrl(JNode? node)
        {
            if (node is JString text) return string.Equals(text.Value, PlaceholderUrl, StringComparison.Ordinal);
            if (node is JArray array && array.Count > 0)
            {
                for (var i = 0; i < array.Count; i++)
                {
                    if (array[i] is not JString s || !string.Equals(s.Value, PlaceholderUrl, StringComparison.Ordinal)) return false;
                }
                return true;
            }
            return false;
        }

        public static bool IsPlaceholderHash(JNode? node)
        {
            if (node is JString text) return string.Equals(text.Value, PlaceholderHash, StringComparison.Ordinal);
            if (node is JArray array && array.Count > 0)
            {
                for (var i = 0; i < array.Count; i++)
                {
                    if (array[i] is not JString s || !string.Equals(s.Value, PlaceholderHash, StringComparison.Ordinal)) return false;
                }
                return true;
            }
            return false;
        }

        public static bool IsPlaceholderPair(JNode? url, JNode? hash)
        {
            return IsPlaceholderUrl(url) && IsPlaceholderHash(hash);
        }

        public static bool HasPendingArchitecture(JObject manifest)
        {
            ArgumentNullException.ThrowIfNull(manifest);
            if (manifest["architecture"] is not JObject architecture) return false;
            var hasActive = false;
            var hasPending = false;
            foreach (var property in architecture.Properties)
            {
                if (property.Value is not JObject arch) continue;
                if (IsPlaceholderPair(arch["url"], arch["hash"])) hasPending = true;
                else hasActive = true;
            }
            return hasActive && hasPending;
        }

        public static bool HasActiveArchitecture(JObject architecture)
        {
            ArgumentNullException.ThrowIfNull(architecture);
            foreach (var property in architecture.Properties)
            {
                if (property.Value is JObject arch && !IsPlaceholderPair(arch["url"], arch["hash"])) return true;
            }
            return false;
        }

        public static void SetPlaceholders(JObject architectureObject)
        {
            var currentUrl = architectureObject["url"];
            var currentHash = architectureObject["hash"];
            architectureObject["url"] = CreatePlaceholderUrl(currentUrl);
            architectureObject["hash"] = CreatePlaceholderHash(currentUrl, currentHash);
        }

        private static JNode CreatePlaceholderUrl(JNode? currentUrl)
        {
            if (currentUrl is JArray array && array.Count > 0)
            {
                var result = new JArray();
                for (var i = 0; i < array.Count; i++) result.Add(new JString(PlaceholderUrl));
                return result;
            }
            return new JString(PlaceholderUrl);
        }

        private static JNode CreatePlaceholderHash(JNode? currentUrl, JNode? currentHash)
        {
            var count = 0;
            var useArray = false;
            if (currentHash is JArray hashArray && hashArray.Count > 0)
            {
                count = hashArray.Count;
                useArray = true;
            }
            if (currentUrl is JArray urlArray && urlArray.Count > 0)
            {
                count = Math.Max(count, urlArray.Count);
                useArray = true;
            }
            if (!useArray) return new JString(PlaceholderHash);
            var result = new JArray();
            for (var i = 0; i < count; i++) result.Add(new JString(PlaceholderHash));
            return result;
        }
    }
}
