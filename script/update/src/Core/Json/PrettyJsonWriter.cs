#nullable enable

using System;
using System.IO;
using System.Text;

namespace Abyss.Checkver.Json
{
    public static class PrettyJsonWriter
    {
        public static string Write(JNode node, bool trailingNewline = true)
        {
            ArgumentNullException.ThrowIfNull(node);
            var builder = new StringBuilder(1024);
            WriteNode(builder, node, 0);
            if (trailingNewline) builder.Append('\n');
            return builder.ToString();
        }

        public static void WriteFile(string path, JNode node)
        {
            ArgumentNullException.ThrowIfNull(path);
            var text = Write(node, true);
            File.WriteAllText(path, text, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
        }

        private static void WriteNode(StringBuilder builder, JNode? node, int depth)
        {
            switch (node)
            {
                case null:
                case JNull _:
                    builder.Append("null");
                    break;
                case JBool boolean:
                    builder.Append(boolean.Value ? "true" : "false");
                    break;
                case JNumber number:
                    builder.Append(number.RawText);
                    break;
                case JString text:
                    WriteString(builder, text.Value);
                    break;
                case JArray array:
                    WriteArray(builder, array, depth);
                    break;
                case JObject obj:
                    WriteObject(builder, obj, depth);
                    break;
                default:
                    throw new InvalidOperationException($"Unsupported JSON node type '{node.GetType().Name}'.");
            }
        }

        private static void WriteArray(StringBuilder builder, JArray array, int depth)
        {
            if (array.Count == 0)
            {
                builder.Append("[]");
                return;
            }

            builder.Append("[\n");
            for (var i = 0; i < array.Count; i++)
            {
                AppendIndent(builder, depth + 1);
                WriteNode(builder, array[i], depth + 1);
                if (i < array.Count - 1) builder.Append(',');
                builder.Append('\n');
            }
            AppendIndent(builder, depth);
            builder.Append(']');
        }

        private static void WriteObject(StringBuilder builder, JObject obj, int depth)
        {
            if (obj.Properties.Count == 0)
            {
                builder.Append("{}");
                return;
            }

            builder.Append("{\n");
            for (var i = 0; i < obj.Properties.Count; i++)
            {
                var property = obj.Properties[i];
                AppendIndent(builder, depth + 1);
                WriteString(builder, property.Key);
                builder.Append(": ");
                WriteNode(builder, property.Value, depth + 1);
                if (i < obj.Properties.Count - 1) builder.Append(',');
                builder.Append('\n');
            }
            AppendIndent(builder, depth);
            builder.Append('}');
        }

        private static void AppendIndent(StringBuilder builder, int depth)
        {
            builder.Append(' ', depth * 2);
        }

        private static void WriteString(StringBuilder builder, string value)
        {
            builder.Append('"');
            foreach (var c in value)
            {
                switch (c)
                {
                    case '"': builder.Append("\\\""); break;
                    case '\\': builder.Append("\\\\"); break;
                    case '\b': builder.Append("\\b"); break;
                    case '\f': builder.Append("\\f"); break;
                    case '\n': builder.Append("\\n"); break;
                    case '\r': builder.Append("\\r"); break;
                    case '\t': builder.Append("\\t"); break;
                    default:
                        if (c < 0x20)
                        {
                            builder.Append("\\u");
                            builder.Append(((int)c).ToString("x4"));
                        }
                        else
                        {
                            builder.Append(c);
                        }
                        break;
                }
            }
            builder.Append('"');
        }
    }
}
