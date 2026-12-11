import Darwin
import Foundation

public final class FileWatcher: @unchecked Sendable {
    private struct FileStats: Equatable {
        let inode: UInt64
        let size: off_t
        let mtimeSec: Int
        let mtimeNsec: Int

        init?(path: String) {
            var st = stat()
            guard stat(path, &st) == 0 else { return nil }
            self.inode = UInt64(st.st_ino)
            self.size = st.st_size
            self.mtimeSec = st.st_mtimespec.tv_sec
            self.mtimeNsec = st.st_mtimespec.tv_nsec
        }
    }

    public let url: URL
    public let debounceInterval: TimeInterval

    private let parentURL: URL
    private let onChange: @Sendable () -> Void
    private let queue: DispatchQueue

    private var fileSource: DispatchSourceFileSystemObject?
    private var directorySource: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private var lastStats: FileStats?
    private var isStopped = false

    public init(
        url: URL,
        debounceInterval: TimeInterval = 0.08,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.url = url.standardizedFileURL
        self.parentURL = self.url.deletingLastPathComponent()
        self.debounceInterval = debounceInterval
        self.onChange = onChange
        self.queue = DispatchQueue(label: "com.bitwarehouse.markyd.filewatcher.\(UUID().uuidString)")
    }

    deinit {
        stop()
    }

    public func start() {
        queue.sync {
            isStopped = false
            lastStats = FileStats(path: url.path)
            attachFileSourceIfPossible()
            attachDirectorySourceIfPossible()
        }
    }

    public func stop() {
        queue.sync {
            isStopped = true
            debounceWorkItem?.cancel()
            debounceWorkItem = nil
            fileSource?.cancel()
            fileSource = nil
            directorySource?.cancel()
            directorySource = nil
        }
    }

    private func attachFileSourceIfPossible() {
        fileSource?.cancel()
        fileSource = nil

        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete, .attrib],
            queue: queue
        )

        source.setEventHandler { [weak self] in
            guard let self, !self.isStopped else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                self.attachFileSourceIfPossible()
            }
            self.lastStats = FileStats(path: self.url.path)
            self.scheduleDebouncedChange()
        }

        source.setCancelHandler {
            close(fd)
        }

        fileSource = source
        source.resume()
    }

    private func attachDirectorySourceIfPossible() {
        directorySource?.cancel()
        directorySource = nil

        let fd = open(parentURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename],
            queue: queue
        )

        source.setEventHandler { [weak self] in
            guard let self, !self.isStopped else { return }
            let currentStats = FileStats(path: self.url.path)
            guard let currentStats else {
                return
            }

            let inodeChanged = currentStats.inode != self.lastStats?.inode
            let statsChanged = currentStats != self.lastStats

            if inodeChanged || self.fileSource == nil {
                self.attachFileSourceIfPossible()
            }

            if statsChanged {
                self.lastStats = currentStats
                self.scheduleDebouncedChange()
            }
        }

        source.setCancelHandler {
            close(fd)
        }

        directorySource = source
        source.resume()
    }

    private func scheduleDebouncedChange() {
        debounceWorkItem?.cancel()
        let callback = onChange
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, !self.isStopped else { return }
            callback()
        }
        debounceWorkItem = workItem
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }
}
