#nullable enable

using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;

namespace Abyss.Checkver.Json
{
    public abstract class JNode
    {
    }

    public sealed class JNull : JNode
    {
        public static JNull Instance { get; } = new JNull();
        private JNull() { }
    }

    public sealed class JBool : JNode
    {
        public JBool(bool value) { Value = value; }
        public bool Value { get; }
    }

    public sealed class JNumber : JNode
    {
        public JNumber(string rawText)
        {
            ArgumentNullException.ThrowIfNull(rawText);
            RawText = rawText;
        }
        public string RawText { get; }
    }

    public sealed class JString : JNode
    {
        public JString(string value)
        {
            ArgumentNullException.ThrowIfNull(value);
            Value = value;
        }
        public string Value { get; }
    }

    public sealed class JArray : JNode
    {
        private readonly List<JNode?> _items = new List<JNode?>();

        public IReadOnlyList<JNode?> Items => _items;
        public int Count => _items.Count;

        public JNode? this[int index]
        {
            get => _items[index];
            set => _items[index] = value;
        }

        public void Add(JNode? node) => _items.Add(node);
        public JArray AddString(string value) { _items.Add(new JString(value)); return this; }
        public void Clear() => _items.Clear();
    }

    public sealed class JObject : JNode
    {
        private readonly List<KeyValuePair<string, JNode?>> _properties = new List<KeyValuePair<string, JNode?>>();

        public IReadOnlyList<KeyValuePair<string, JNode?>> Properties => _properties;

        public JNode? this[string key]
        {
            get
            {
                var index = IndexOf(key);
                return index >= 0 ? _properties[index].Value : null;
            }
            set
            {
                var index = IndexOf(key);
                if (index >= 0) _properties[index] = new KeyValuePair<string, JNode?>(key, value);
                else _properties.Add(new KeyValuePair<string, JNode?>(key, value));
            }
        }

        public bool ContainsKey(string key) => IndexOf(key) >= 0;

        public bool Remove(string key)
        {
            var index = IndexOf(key);
            if (index < 0) return false;
            _properties.RemoveAt(index);
            return true;
        }

        public string? GetString(string key)
        {
            return this[key] is JString value ? value.Value : null;
        }

        public JObject? GetObject(string key) => this[key] as JObject;
        public JArray? GetArray(string key) => this[key] as JArray;
        public JBool? GetBool(string key) => this[key] as JBool;

        public void Add(string key, JNode? value)
        {
            if (ContainsKey(key))
            {
                throw new InvalidOperationException($"Duplicate JSON property '{key}'.");
            }
            _properties.Add(new KeyValuePair<string, JNode?>(key, value));
        }

        private int IndexOf(string key)
        {
            for (var i = 0; i < _properties.Count; i++)
            {
                if (string.Equals(_properties[i].Key, key, StringComparison.Ordinal)) return i;
            }
            return -1;
        }
    }
}
