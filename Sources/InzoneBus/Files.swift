import CSystemd

private let maximumSize = 16 * 1024 * 1024

@c(inzone_dbus_copy_file)
public func copyFile(
    _ descriptor: Int32, _ limit: Int, _ bytes: UnsafeMutablePointer<UnsafeMutableRawPointer?>?,
    _ length: UnsafeMutablePointer<Int>?
) -> Int32 {
    guard let bytes, let length, (0...maximumSize).contains(limit) else { return -EINVAL }
    bytes.pointee = nil
    length.pointee = 0
    var metadata = stat()
    guard fstat(descriptor, &metadata) == 0 else { return -inzone_errno_location().pointee }
    guard metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), metadata.st_size >= 0 else { return -EINVAL }
    guard metadata.st_size <= limit else { return -EFBIG }
    let size = Int(metadata.st_size)
    guard let copy = malloc(size + 1) else { return -ENOMEM }
    // A second reader may share the open file description. Leave its offset intact.
    var offset = 0
    while offset <= size {
        let count = pread(descriptor, copy + offset, size + 1 - offset, offset)
        if count < 0 {
            let code = inzone_errno_location().pointee
            if code == EINTR { continue }
            free(copy)
            return -code
        }
        if count == 0 { break }
        offset += count
    }
    guard offset == size else {
        free(copy)
        return -EIO
    }
    bytes.pointee = copy
    length.pointee = size
    return 0
}

@c(inzone_dbus_data_file)
public func exportFile(_ bytes: UnsafeRawPointer?, _ length: Int) -> Int32 {
    guard (0...maximumSize).contains(length), length == 0 || bytes != nil else { return -EINVAL }
    let fd = memfd_create("inzone-export", UInt32(MFD_CLOEXEC | MFD_ALLOW_SEALING))
    guard fd >= 0 else { return -inzone_errno_location().pointee }
    var offset = 0
    while offset < length {
        let count = write(fd, bytes! + offset, length - offset)
        if count <= 0 {
            let code = count == 0 ? EIO : inzone_errno_location().pointee
            if code == EINTR { continue }
            _ = close(fd)
            return -code
        }
        offset += count
    }
    let seals = F_SEAL_WRITE | F_SEAL_GROW | F_SEAL_SHRINK | F_SEAL_SEAL
    guard lseek(fd, 0, SEEK_SET) >= 0, inzone_fcntl(fd, F_ADD_SEALS, seals) >= 0 else {
        let code = inzone_errno_location().pointee
        _ = close(fd)
        return -code
    }
    return fd
}
