#nullable enable
using System;
using System.Collections.Generic;
using System.Xml;
using System.Xml.XPath;
using Abyss.Checkver.Core;

namespace Abyss.Checkver.Extract
{
    public static class XPathEvaluator
    {
        public static IReadOnlyList<string> EvaluateTextValues(string xmlText, string xpath)
        {
            if (string.IsNullOrWhiteSpace(xmlText)) throw new CheckverException("XPath input is empty.");
            if (string.IsNullOrWhiteSpace(xpath)) throw new CheckverException("XPath expression must not be empty.");

            var document = new XmlDocument { XmlResolver = null };
            try
            {
                document.LoadXml(xmlText);
            }
            catch (XmlException exception)
            {
                throw new CheckverException($"Invalid XML input for XPath extraction: {exception.Message}", exception);
            }

            var manager = new XmlNamespaceManager(document.NameTable);
            if (document.DocumentElement != null)
            {
                CollectNamespaces(document.DocumentElement, manager);
            }

            var expression = xpath;
            var defaultNamespace = document.DocumentElement?.GetNamespaceOfPrefix(string.Empty);
            if (!string.IsNullOrEmpty(defaultNamespace) && !expression.Contains(":"))
            {
                expression = System.Text.RegularExpressions.Regex.Replace(
                    expression,
                    "/([^:/]+)(?=/|$)",
                    "/ns:$1",
                    System.Text.RegularExpressions.RegexOptions.CultureInvariant);
                if (!manager.HasNamespace("ns")) manager.AddNamespace("ns", defaultNamespace!);
            }

            XmlNodeList? nodes;
            try
            {
                nodes = document.SelectNodes(expression, manager);
            }
            catch (XPathException exception)
            {
                throw new CheckverException($"Invalid XPath expression '{xpath}': {exception.Message}", exception);
            }

            var result = new List<string>();
            if (nodes != null)
            {
                foreach (XmlNode node in nodes)
                {
                    result.Add(node.InnerText);
                }
            }
            return result;
        }

        private static void CollectNamespaces(XmlElement element, XmlNamespaceManager manager)
        {
            foreach (XmlAttribute attribute in element.Attributes)
            {
                if (attribute.Prefix == "xmlns")
                {
                    manager.AddNamespace(attribute.LocalName, attribute.Value);
                }
                else if (attribute.Name == "xmlns")
                {
                    // Default namespace is handled separately if needed.
                }
            }
            for (var i = 0; i < element.ChildNodes.Count; i++)
            {
                if (element.ChildNodes[i] is XmlElement child) CollectNamespaces(child, manager);
            }
        }
    }
}
