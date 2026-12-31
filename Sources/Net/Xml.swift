import Foundation

/// Minimal namespace-tolerant XML tree built with Foundation's XMLParser.
final class XNode {
    let name: String
    var attrs: [String: String] = [:]
    var children: [XNode] = []
    var text: String = ""

    init(name: String) {
        self.name = name
    }

    var value: String {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func attr(_ key: String) -> String {
        if let v = attrs[key] { return v }
        for (k, v) in attrs {
            if let colon = k.lastIndex(of: ":"), String(k[k.index(after: colon)...]) == key { return v }
        }
        return ""
    }

    /// Direct children with the given local name.
    func kids(_ local: String) -> [XNode] {
        return children.filter { $0.name == local }
    }

    /// First direct child with the given local name.
    func first(_ local: String) -> XNode? {
        for c in children where c.name == local { return c }
        return nil
    }

    /// First direct child's trimmed value, or "".
    func val(_ local: String) -> String {
        return first(local)?.value ?? ""
    }

    /// All descendants (depth first, excluding self) with the given local name.
    func descendants(_ local: String) -> [XNode] {
        var out: [XNode] = []
        for c in children {
            if c.name == local { out.append(c) }
            out.append(contentsOf: c.descendants(local))
        }
        return out
    }

    /// First descendant (depth first, excluding self) with the given local name.
    func firstDescendant(_ local: String) -> XNode? {
        for c in children {
            if c.name == local { return c }
            if let found = c.firstDescendant(local) { return found }
        }
        return nil
    }
}

final class XNodeBuilder: NSObject, XMLParserDelegate {
    var root: XNode?
    private var stack: [XNode] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        var local = elementName
        if let colon = local.lastIndex(of: ":") {
            local = String(local[local.index(after: colon)...])
        }
        let node = XNode(name: local)
        node.attrs = attributeDict
        if let parent = stack.last {
            parent.children.append(node)
        } else {
            root = node
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if let current = stack.last {
            current.text += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if !stack.isEmpty {
            stack.removeLast()
        }
    }
}

func parseXml(_ data: Data) -> XNode? {
    let parser = XMLParser(data: data)
    let builder = XNodeBuilder()
    parser.delegate = builder
    _ = parser.parse()
    return builder.root
}

func parseXml(_ text: String) -> XNode? {
    guard let data = text.data(using: .utf8) else { return nil }
    return parseXml(data)
}
