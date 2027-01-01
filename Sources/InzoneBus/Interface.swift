import CSystemd

// Static strings keep the transport independent of Foundation and the host Swift runtime.
public typealias CString = UnsafePointer<CChar>
public typealias OwnedString = UnsafeMutablePointer<CChar>
public typealias StringOutput = UnsafeMutablePointer<OwnedString?>

func cString(_ text: StaticString) -> CString {
    UnsafeRawPointer(text.utf8Start).assumingMemoryBound(to: CChar.self)
}

enum ControlBus {
    static var name: CString { cString("dev.zeroday0619") }
    static var path: CString { cString("/dev/zeroday0619") }
    static var interface: CString { cString("dev.zeroday0619.Control1") }
    static var signal: CString { cString("StateChanged") }
}

struct Signature {
    let input: StaticString
    let output: StaticString

    var returnsFile: Bool { Int(output.utf8Start.pointee) == SD_BUS_TYPE_UNIX_FD }
}

func controlMethods(_ visit: (StaticString, StaticString, StaticString) -> Void) {
    visit("GetState", "", "s")
    visit("ActivateProfile", "s", "s")
    visit("SetProfileOptions", "ss", "s")
    visit("SetDeviceField", "si", "s")
    visit("SetPlaybackVolume", "si", "s")
    visit("SetHostField", "si", "s")
    visit("CreateProfile", "ss", "s")
    visit("RenameProfile", "ss", "s")
    visit("DeleteProfile", "s", "s")
    visit("ApplyPreset", "ss", "s")
    visit("BindApplication", "ssi", "s")
    visit("RemoveApplication", "s", "s")
    visit("SetAutomationEnabled", "b", "s")
    visit("CloneProfile", "ss", "s")
    visit("ImportSettings", "s", "s")
    visit("ExportSettings", "", "s")
    visit("ListWindows", "h", "s")
    visit("ImportWindows", "shi", "s")
    visit("ExportWindows", "s", "h")
    visit("ImportWindowsCollection", "h", "s")
    visit("ReplaceWindowsCollection", "h", "s")
    visit("ExportWindowsCollection", "", "h")
    visit("ImportPersonalization", "hhb", "s")
    visit("ResetPersonalization", "", "s")
    visit("RetryPersonalizationCleanup", "", "s")
    visit("GetPersonalizationCleanupStatus", "", "s")
}

func signature(for method: CString) -> Signature? {
    var found: Signature?
    controlMethods { name, input, output in
        if strcmp(method, cString(name)) == 0 {
            found = Signature(input: input, output: output)
        }
    }
    return found
}

func failure(_ result: Int32, _ message: CString?, to output: StringOutput?) -> Int32 {
    if let message {
        output?.pointee = strdup(message)
    } else {
        output?.pointee = strdup(strerror(-result))
    }
    return result
}

@c(inzone_dbus_free)
public func releaseString(_ text: UnsafeMutablePointer<CChar>?) {
    free(text)
}

// Build the introspection document from the same signatures that drive both endpoints.
private func describeInterface(_ emit: (UnsafePointer<UInt8>, Int) -> Void) {
    func text(_ value: StaticString) { emit(value.utf8Start, value.utf8CodeUnitCount) }
    text("<node><interface name=\"org.freedesktop.DBus.Introspectable\">")
    text("<method name=\"Introspect\"><arg type=\"s\" direction=\"out\"/></method></interface>")
    text("<interface name=\"dev.zeroday0619.Control1\">")
    controlMethods { name, input, output in
        text("<method name=\"")
        text(name)
        text("\">")
        for index in 0..<input.utf8CodeUnitCount {
            text("<arg direction=\"in\" type=\"")
            emit(input.utf8Start + index, 1)
            text("\"/>")
        }
        text("<arg direction=\"out\" type=\"")
        text(output)
        text("\"/></method>")
    }
    text("<signal name=\"StateChanged\"><arg type=\"s\" name=\"stateJSON\"/></signal></interface></node>")
}

func introspection() -> OwnedString? {
    var size = 0
    describeInterface { _, count in size += count }
    guard let bytes = malloc(size + 1) else { return nil }
    var offset = 0
    describeInterface { source, count in
        memcpy(bytes + offset, source, count)
        offset += count
    }
    bytes.storeBytes(of: UInt8(0), toByteOffset: size, as: UInt8.self)
    return bytes.assumingMemoryBound(to: CChar.self)
}
