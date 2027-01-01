#nullable enable

using System;
using System.IO;
using System.Text;
using System.Text.Json;

namespace Abyss.Checkver.Json
{
    public static class JsonParser
    {
        public static JNode Parse(string json)
        {
            ArgumentNullException.ThrowIfNull(json);
            using var document = JsonDocument.Parse(json, new JsonDocumentOptions
            {
                AllowTrailingCommas = false,
                CommentHandling = JsonCommentHandling.Disallow
            });
            return ConvertElement(document.RootElement);
        }

        public static JNode ParseFile(string path)
        {
            ArgumentNullException.ThrowIfNull(path);
            var text = File.ReadAllText(path, Encoding.UTF8);
            return Parse(text);
        }

        private static JNode ConvertElement(JsonElement element)
        {
            switch (element.ValueKind)
            {
                case JsonValueKind.Object:
                    var obj = new JObject();
                    foreach (var property in element.EnumerateObject())
                    {
                        obj.Add(property.Name, ConvertElement(property.Value));
                    }
                    return obj;
                case JsonValueKind.Array:
                    var array = new JArray();
                    foreach (var item in element.EnumerateArray())
                    {
                        array.Add(ConvertElement(item));
                    }
                    return array;
                case JsonValueKind.String:
                    return new JString(element.GetString() ?? string.Empty);
                case JsonValueKind.Number:
                    return new JNumber(element.GetRawText());
                case JsonValueKind.True:
                    return new JBool(true);
                case JsonValueKind.False:
                    return new JBool(false);
                case JsonValueKind.Null:
                    return JNull.Instance;
                default:
                    throw new JsonException($"Unsupported JSON value kind '{element.ValueKind}'.");
            }
        }
    }
}
