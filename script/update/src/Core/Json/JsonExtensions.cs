#nullable enable

using System;
using System.Collections.Generic;
using System.Globalization;

namespace Abyss.Checkver.Json
{
    public static class JsonExtensions
    {
        public static JObject AsObject(this JNode? node, string context)
        {
            return node as JObject ?? throw new InvalidOperationException($"Expected JSON object for {context}.");
        }

        public static JArray AsArray(this JNode? node, string context)
        {
            return node as JArray ?? throw new InvalidOperationException($"Expected JSON array for {context}.");
        }

        public static string? GetStringOrNull(this JObject obj, params string[] keys)
        {
            foreach (var key in keys)
            {
                if (obj[key] is JString value) return value.Value;
            }
            return null;
        }

        public static bool GetBoolOrDefault(this JObject obj, bool defaultValue, params string[] keys)
        {
            foreach (var key in keys)
            {
                if (obj[key] is JBool value) return value.Value;
            }
            return defaultValue;
        }

        public static long? GetLongOrNull(this JObject obj, params string[] keys)
        {
            foreach (var key in keys)
            {
                if (obj[key] is JNumber number && long.TryParse(number.RawText, NumberStyles.Integer, CultureInfo.InvariantCulture, out var value))
                {
                    return value;
                }
            }
            return null;
        }

        public static int? GetIntOrNull(this JObject obj, params string[] keys)
        {
            var value = obj.GetLongOrNull(keys);
            return value.HasValue && value.Value >= int.MinValue && value.Value <= int.MaxValue ? (int)value.Value : null;
        }

        public static DateTimeOffset? GetDateOrNull(this JObject obj, params string[] keys)
        {
            foreach (var key in keys)
            {
                if (obj[key] is JString text && !string.IsNullOrWhiteSpace(text.Value))
                {
                    if (DateTimeOffset.TryParse(text.Value, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var value))
                    {
                        return value;
                    }
                }
            }
            return null;
        }

        public static IEnumerable<JObject> EnumerateObjects(this JArray array)
        {
            foreach (var item in array.Items)
            {
                if (item is JObject obj) yield return obj;
            }
        }

        public static bool IsNullOrJsonNull(this JNode? node)
        {
            return node == null || node is JNull;
        }

        public static string ToScalarString(this JNode? node)
        {
            return node switch
            {
                JString text => text.Value,
                JNumber number => number.RawText,
                JBool boolean => boolean.Value ? "true" : "false",
                JNull or null => string.Empty,
                _ => throw new InvalidOperationException("Expected a JSON scalar value.")
            };
        }

        public static JNode DeepClone(this JNode node)
        {
            switch (node)
            {
                case JObject obj:
                    var clonedObject = new JObject();
                    foreach (var property in obj.Properties)
                    {
                        clonedObject[property.Key] = property.Value?.DeepClone() ?? JNull.Instance;
                    }
                    return clonedObject;
                case JArray array:
                    var clonedArray = new JArray();
                    foreach (var item in array.Items)
                    {
                        clonedArray.Add(item?.DeepClone() ?? JNull.Instance);
                    }
                    return clonedArray;
                case JString text:
                    return new JString(text.Value);
                case JNumber number:
                    return new JNumber(number.RawText);
                case JBool boolean:
                    return new JBool(boolean.Value);
                case JNull:
                    return JNull.Instance;
                default:
                    throw new InvalidOperationException($"Unsupported JSON node type '{node.GetType().Name}'.");
            }
        }
    }
}
