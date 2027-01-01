import CCommandSystem
import CInzoneDBus

private let maximumFile = 16 * 1024 * 1024

func homePath(_ suffix: String) -> String? {
    guard let home = getenv("HOME"), home.pointee == 47 else { return nil }
    return String(cString: home) + "/" + suffix
}

private func expanded(_ input: String) -> String {
    if input.utf8.starts(with: "~/".utf8) {
        return homePath(String(decoding: input.utf8.dropFirst(2), as: UTF8.self)) ?? input
    }
    return input
}

func openInput(_ path: String, limit: Int = maximumFile) throws(CommandFailure) -> Int32 {
    let fd = inzone_command_open(expanded(path), O_RDONLY | O_CLOEXEC | O_NONBLOCK, 0)
    guard fd >= 0 else { throw .io("Cannot open input file") }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
          info.st_size >= 0, info.st_size <= limit else {
        _ = close(fd)
        throw CommandFailure(1, "io_error", "Expected a regular file of at most \(limit) bytes.")
    }
    return fd
}

func readText(_ path: String, limit: Int) throws(CommandFailure) -> String {
    let fd = try openInput(path, limit: limit)
    defer { _ = close(fd) }
    var bytes: UnsafeMutableRawPointer?
    var length = 0
    guard inzone_dbus_copy_file(fd, limit, &bytes, &length) == 0, let bytes else {
        throw CommandFailure(1, "io_error", "Could not read a stable input file.")
    }
    defer { free(bytes) }
    let view = UnsafeRawBufferPointer(start: bytes, count: length)
    guard !view.contains(0), let text = String(validating: view, as: UTF8.self) else {
        throw CommandFailure(1, "io_error", "The input file must be UTF-8 text without NUL bytes.")
    }
    return text
}

func publish(_ fd: Int32, to path: String, replace: Bool) throws(CommandFailure) {
    var bytes: UnsafeMutableRawPointer?
    var length = 0
    guard inzone_dbus_copy_file(fd, maximumFile, &bytes, &length) == 0, let bytes else {
        throw CommandFailure(1, "io_error", "The service returned an unreadable or oversized export.")
    }
    defer { free(bytes) }
    try publish(UnsafeRawPointer(bytes), count: length, to: path, replace: replace)
}

func publish(_ text: String, to path: String) throws(CommandFailure) {
    guard let source = strdup(text + "\n") else { throw .io("Cannot allocate export buffer") }
    defer { free(source) }
    try publish(UnsafeRawPointer(source), count: strlen(source), to: path, replace: true)
}

private func createParents(of destination: String) throws(CommandFailure) {
    guard let buffer = strdup(destination) else { throw .io("Cannot allocate output path") }
    defer { free(buffer) }
    var cursor = buffer + 1
    while cursor.pointee != 0 {
        if cursor.pointee == 47 {
            cursor.pointee = 0
            if mkdir(buffer, 0o700) != 0 && inzone_command_errno().pointee != EEXIST {
                throw .io("Cannot create output directory")
            }
            cursor.pointee = 47
        }
        cursor += 1
    }
}

private func publish(
    _ bytes: UnsafeRawPointer, count: Int, to path: String, replace: Bool
) throws(CommandFailure) {
    // Stage in the target directory so a failed write cannot truncate an existing export.
    let destination = expanded(path)
    guard !destination.isEmpty, destination.utf8.last != 47 else { throw .usage("Expected an output file.") }
    try createParents(of: destination)
    guard let temporary = strdup(destination + ".inzone-XXXXXX") else { throw .io("Cannot allocate output path") }
    defer { free(temporary) }
    let fd = mkostemp(temporary, O_CLOEXEC)
    guard fd >= 0 else { throw .io("Cannot create temporary output file") }
    var committed = false
    defer {
        _ = close(fd)
        if !committed { _ = unlink(temporary) }
    }
    var offset = 0
    while offset < count {
        let written = write(fd, bytes + offset, count - offset)
        if written < 0 && inzone_command_errno().pointee == EINTR { continue }
        guard written > 0 else { throw .io("Cannot write output file") }
        offset += written
    }
    guard fchmod(fd, 0o600) == 0, fsync(fd) == 0 else { throw .io("Cannot synchronize export") }
    let flags: UInt32 = replace ? 0 : UInt32(RENAME_NOREPLACE)
    guard renameat2(AT_FDCWD, temporary, AT_FDCWD, destination, flags) == 0 else {
        if !replace && inzone_command_errno().pointee == EEXIST {
            throw CommandFailure(1, "file_exists", "Output exists. Use --force to replace the collection.")
        }
        throw .io("Cannot publish output file")
    }
    committed = true
}

func legacyUnitsPresent() -> Bool {
    for name in ["inzone-profile-auto.service", "inzone-filter-chain.service"] {
        guard let path = homePath(".config/systemd/user/" + name),
              let contents = try? readText(path, limit: 65536) else { continue }
        for line in contents.utf8.split(separator: 10) where line.starts(with: "ExecStart=".utf8) {
            if String(decoding: line, as: UTF8.self).withCString({ strstr($0, "/inzone-profile") != nil }) {
                return true
            }
        }
    }
    return false
}

func sibling(_ name: String) throws(CommandFailure) -> String {
    let size = Int(PATH_MAX)
    let pointer = UnsafeMutablePointer<CChar>.allocate(capacity: size + 1)
    defer { pointer.deallocate() }
    let count = readlink("/proc/self/exe", pointer, size)
    guard count > 0, count < size else { throw .io("Cannot locate the running executable") }
    pointer[count] = 0
    guard let slash = strrchr(pointer, 47) else { throw .io("Cannot locate the executable directory") }
    slash[1] = 0
    return String(cString: pointer) + name
}

func launchGUI(environment: Arguments, waitForExit: Bool = false) throws(CommandFailure) {
    var path = try sibling("inzone-gui")
    if waitForExit, access(path, X_OK) != 0, let local = homePath(".local/bin/inzone-gui") {
        path = local
    }
    guard access(path, X_OK) == 0 else {
        throw CommandFailure(1, "gui_unavailable", "The desktop interface is not installed. Run make gui-install.")
    }
    guard let executable = strdup(path) else { throw .io("Cannot prepare desktop launch") }
    defer { free(executable) }
    var actions = posix_spawn_file_actions_t()
    guard posix_spawn_file_actions_init(&actions) == 0 else { throw .io("Cannot prepare desktop launch") }
    defer { posix_spawn_file_actions_destroy(&actions) }
    // A detached desktop must not keep either of the caller's pipes open.
    for fd in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] where !waitForExit {
        let flags = fd == STDIN_FILENO ? O_RDONLY : O_WRONLY
        let result = posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", flags, 0)
        guard result == 0 else { throw CommandFailure(1, "gui_unavailable", String(cString: strerror(result))) }
    }
    var child: pid_t = 0
    var arguments: [UnsafeMutablePointer<CChar>?] = [executable, nil]
    let status = posix_spawn(&child, executable, &actions, nil, &arguments, environment)
    guard status == 0 else { throw CommandFailure(1, "gui_unavailable", String(cString: strerror(status))) }
    guard waitForExit else { return }
    var disposition: Int32 = 0
    while waitpid(child, &disposition, 0) < 0 {
        if inzone_command_errno().pointee != EINTR { throw .io("Cannot wait for the desktop interface") }
    }
    if disposition != 0 {
        let signal = disposition & 0x7f
        let reason = signal == 0 ? "status \(disposition >> 8)" : "signal \(signal)"
        throw CommandFailure(1, "gui_failed", "The desktop interface exited with \(reason).")
    }
}
