// Generate Embedded Swift metadata from the two version-one blur protocols.
import Foundation
import FoundationXML

struct InvalidProtocol: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

func attribute(_ element: XMLElement, _ name: String) throws -> String {
    guard let value = element.attribute(forName: name)?.stringValue, !value.isEmpty,
          value.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }) else {
        throw InvalidProtocol("Missing or unsupported \(name) attribute.")
    }
    return value
}

func symbol(_ name: String) -> String {
    name.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
}

func generate(_ interfaces: [XMLElement]) throws -> String {
    var definitions: [String] = []
    var records: [String] = []
    let names = try interfaces.map { try attribute($0, "name") }
    var message = 0
    var argument = 0
    for (index, interface) in interfaces.enumerated() {
        guard try attribute(interface, "version") == "1" else { throw InvalidProtocol("Expected version one.") }
        let name = names[index]
        let requests = interface.elements(forName: "request")
        let events = interface.elements(forName: "event")
        definitions.append("enum \(symbol(name)) {")
        definitions.append("    static let index = \(index)")
        let methods = requests.isEmpty ? "nil" : "UnsafePointer(messages + \(message))"
        let signals = events.isEmpty ? "nil" : "UnsafePointer(messages + \(message + requests.count))"
        records.append("""
                interfaces[\(index)] = wl_interface(
                    name: literal("\(name)"), version: 1, method_count: \(requests.count), methods: \(methods),
                    event_count: \(events.count), events: \(signals))
            """)
        for group in [requests, events] {
            for (opcode, entry) in group.enumerated() {
                let member = try attribute(entry, "name")
                definitions.append("    static let \(entry.name!)\(symbol(member)): UInt32 = \(opcode)")
                let args = entry.elements(forName: "arg")
                let types = args.isEmpty ? "nil" : "types + \(argument)"
                var signature = ""
                for arg in args {
                    if arg.attribute(forName: "allow-null")?.stringValue == "true" { signature += "?" }
                    let type = try attribute(arg, "type")
                    guard let code = ["uint": "u", "new_id": "n", "object": "o"][type] else {
                        throw InvalidProtocol("Unsupported argument type \(type).")
                    }
                    signature += code
                    if type != "uint" {
                        let target = try attribute(arg, "interface")
                        let ref: String
                        switch target {
                        case "wl_surface": ref = "surface"
                        case "wl_region": ref = "region"
                        default:
                            guard let id = names.firstIndex(of: target) else {
                                throw InvalidProtocol("Unresolved interface \(target).")
                            }
                            ref = "UnsafePointer(interfaces + \(id))"
                        }
                        records.append("    types[\(argument)] = \(ref)")
                    }
                    argument += 1
                }
                records.append("    messages[\(message)] = wl_message(name: literal(\"\(member)\"), signature: literal(\"\(signature)\"), types: \(types))")
                message += 1
            }
        }
        for group in interface.elements(forName: "enum") where group.attribute(forName: "name")?.stringValue == "capability" {
            for entry in group.elements(forName: "entry") {
                let key = try attribute(entry, "name")
                guard let mask = UInt32(try attribute(entry, "value")) else { throw InvalidProtocol("Invalid mask.") }
                definitions.append("    static let capability\(symbol(key)): UInt32 = \(mask)")
            }
        }
        definitions.append("}\n")
    }
    return """
    // Generated from the checked-in Wayland XML. Regenerate when the protocol changes.
    import CWayland

    \(definitions.joined(separator: "\n"))
    func makeInterfaces(_ surface: UnsafePointer<wl_interface>, _ region: UnsafePointer<wl_interface>)
        -> UnsafePointer<wl_interface>? {
        func literal(_ text: StaticString) -> UnsafePointer<CChar> {
            UnsafeRawPointer(text.utf8Start).assumingMemoryBound(to: CChar.self)
        }
        guard let storage = calloc(1, \(names.count) * MemoryLayout<wl_interface>.stride
                                   + \(message) * MemoryLayout<wl_message>.stride
                                   + \(argument) * MemoryLayout<UnsafePointer<wl_interface>?>.stride) else { return nil }
        let interfaces = storage.bindMemory(to: wl_interface.self, capacity: \(names.count))
        let messages = (storage + \(names.count) * MemoryLayout<wl_interface>.stride)
            .bindMemory(to: wl_message.self, capacity: \(message))
        let types = (storage + \(names.count) * MemoryLayout<wl_interface>.stride + \(message) * MemoryLayout<wl_message>.stride)
            .bindMemory(to: UnsafePointer<wl_interface>?.self, capacity: \(argument))
    \(records.joined(separator: "\n"))
        return UnsafePointer(interfaces)
    }

    """
}

let arguments = CommandLine.arguments
guard arguments.count == 4 else { throw InvalidProtocol("Expected output and two protocol definitions.") }
let interfaces = try arguments.dropFirst(2).flatMap { path -> [XMLElement] in
    let document = try XMLDocument(contentsOf: URL(fileURLWithPath: path), options: [.nodeLoadExternalEntitiesNever])
    guard let root = document.rootElement() else { throw InvalidProtocol("Empty XML document.") }
    return root.elements(forName: "interface").compactMap { $0.copy() as? XMLElement }
}
try generate(interfaces).write(toFile: arguments[1], atomically: true, encoding: .utf8)
