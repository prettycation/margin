#nullable enable

using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace Abyss.Checkver.Json
{
    /// <summary>
    /// Serializes bucket manifests with the canonical field order and 2-space pretty formatting.
    /// Free-form map keys keep their original order; object values inside those maps follow the schema field order.
    /// </summary>
    public static class ManifestJson
    {
        private sealed class FieldRule
        {
            public ObjectRule? Object { get; init; }
            public ObjectRule? ArrayItem { get; init; }
        }

        private sealed class ObjectRule
        {
            public List<KeyValuePair<string, FieldRule>> Fields { get; } = new List<KeyValuePair<string, FieldRule>>();
            public ObjectRule? AdditionalProperty { get; private set; }

            public ObjectRule Add(string name, ObjectRule? child = null, ObjectRule? arrayItem = null)
            {
                Fields.Add(new KeyValuePair<string, FieldRule>(name, new FieldRule { Object = child, ArrayItem = arrayItem }));
                return this;
            }

            public ObjectRule WithAdditionalProperty(ObjectRule child)
            {
                AdditionalProperty = child;
                return this;
            }
        }

        private static readonly ObjectRule RootOrder = BuildRootOrder();

        public static JNode Sort(JNode node)
        {
            ArgumentNullException.ThrowIfNull(node);
            return node is JObject obj ? SortObject(obj, RootOrder) : node;
        }

        public static string Write(JNode node, bool trailingNewline = true)
        {
            return PrettyJsonWriter.Write(Sort(node), trailingNewline);
        }

        public static void WriteFile(string path, JNode node)
        {
            ArgumentNullException.ThrowIfNull(path);
            File.WriteAllText(path, Write(node, true), new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
        }

        private static JObject SortObject(JObject node, ObjectRule rule)
        {
            var result = new JObject();
            var used = new HashSet<string>(StringComparer.Ordinal);
            foreach (var field in rule.Fields)
            {
                if (!node.ContainsKey(field.Key)) continue;
                result[field.Key] = SortFieldValue(node[field.Key], field.Value);
                used.Add(field.Key);
            }
            foreach (var property in node.Properties)
            {
                if (used.Contains(property.Key)) continue;
                if (rule.AdditionalProperty != null && property.Value is JObject child)
                {
                    result[property.Key] = SortObject(child, rule.AdditionalProperty);
                }
                else
                {
                    result[property.Key] = property.Value;
                }
            }
            return result;
        }

        private static JNode? SortFieldValue(JNode? value, FieldRule rule)
        {
            if (value is JObject obj && rule.Object != null)
            {
                return SortObject(obj, rule.Object);
            }
            if (value is JArray array && rule.ArrayItem != null)
            {
                var result = new JArray();
                foreach (var item in array.Items)
                {
                    result.Add(item is JObject itemObj ? SortObject(itemObj, rule.ArrayItem) : item);
                }
                return result;
            }
            return value;
        }

        private static ObjectRule BuildRootOrder()
        {
            var source = new ObjectRule()
                .Add("type")
                .Add("host")
                .Add("repo")
                .Add("mode")
                .Add("channel")
                .Add("tag")
                .Add("branch")
                .Add("path")
                .Add("id")
                .Add("ext")
                .Add("locale")
                .Add("url")
                .Add("target")
                .Add("render")
                .Add("userAgent")
                .Add("headers")
                .Add("script");

            var extract = new ObjectRule()
                .Add("jsonpath")
                .Add("xpath")
                .Add("regex")
                .Add("replace");

            var select = new ObjectRule()
                .Add("max")
                .Add("order")
                .Add("pick");

            var assetEntry = new ObjectRule()
                .Add("name")
                .Add("url");
            var assets = new ObjectRule().WithAdditionalProperty(assetEntry);

            var transformEntry = new ObjectRule()
                .Add("regex")
                .Add("replace");
            var variableEntry = new ObjectRule()
                .Add("from")
                .Add("jsonpath")
                .Add("xpath")
                .Add("regex")
                .Add("replace")
                .Add("transforms", arrayItem: transformEntry);
            var variables = new ObjectRule().WithAdditionalProperty(variableEntry);

            var checkver = new ObjectRule()
                .Add("source", source)
                .Add("extract", extract)
                .Add("select", select)
                .Add("assets", assets)
                .Add("variables", variables);

            var autoupdateArchitectureEntry = new ObjectRule()
                .Add("url")
                .Add("bin")
                .Add("extract_dir")
                .Add("env_add_path")
                .Add("shortcuts");

            var abyss = BuildAbyssOrder();

            var autoupdate = new ObjectRule()
                .Add("architecture", new ObjectRule()
                    .Add("64bit", autoupdateArchitectureEntry)
                    .Add("arm64", autoupdateArchitectureEntry))
                .Add("url")
                .Add("bin")
                .Add("shortcuts")
                .Add("extract_dir")
                .Add("env_add_path")
                .Add("env_set")
                .Add("persist")
                .Add("notes")
                .Add("abyss", abyss);

            var architectureEntry = new ObjectRule()
                .Add("url")
                .Add("hash")
                .Add("bin")
                .Add("extract_dir")
                .Add("env_add_path")
                .Add("shortcuts");

            var architecture = new ObjectRule()
                .Add("64bit", architectureEntry)
                .Add("arm64", architectureEntry);

            var psmodule = new ObjectRule()
                .Add("name");

            return new ObjectRule()
                .Add("##")
                .Add("version")
                .Add("description")
                .Add("homepage")
                .Add("license", new ObjectRule()
                    .Add("identifier")
                    .Add("url"))
                .Add("notes")
                .Add("depends")
                .Add("suggest")
                .Add("url")
                .Add("hash")
                .Add("architecture", architecture)
                .Add("extract_dir")
                .Add("extract_to")
                .Add("env_set")
                .Add("env_add_path")
                .Add("bin")
                .Add("shortcuts")
                .Add("psmodule", psmodule)
                .Add("persist")
                .Add("abyss", abyss)
                .Add("pre_install")
                .Add("post_install")
                .Add("pre_uninstall")
                .Add("post_uninstall")
                .Add("checkver", checkver)
                .Add("autoupdate", autoupdate);
        }

        private static ObjectRule BuildAbyssOrder()
        {
            var sharedItem = new ObjectRule()
                .Add("value")
                .Add("owner");
            var env = new ObjectRule()
                .Add("shared", new ObjectRule().WithAdditionalProperty(sharedItem))
                .Add("path");
            return new ObjectRule()
                .Add("command")
                .Add("renamed", new ObjectRule()
                    .Add("new")
                    .Add("old"))
                .Add("deprecated", new ObjectRule()
                    .Add("new"))
                .Add("conflict")
                .Add("admin")
                .Add("location")
                .Add("link")
                .Add("service")
                .Add("env", env)
                .Add("install", new ObjectRule()
                    .Add("method")
                    .Add("installer")
                    .Add("argument")
                    .Add("log")
                    .Add("timeout")
                    .Add("package_family_name")
                    .Add("font_type"))
                .Add("uninstall", new ObjectRule()
                    .Add("uninstaller")
                    .Add("argument")
                    .Add("log")
                    .Add("timeout")
                    .Add("stop_process")
                    .Add("manual")
                    .Add("cleanup"))
                .Add("update", new ObjectRule()
                    .Add("deny")
                    .Add("hold"));
        }
    }
}
