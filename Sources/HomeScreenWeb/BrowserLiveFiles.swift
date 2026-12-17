#if DEBUG
import Darwin
import Dispatch
import Foundation

/// Delivers UTF-8 overrides from an explicitly trusted local development directory.
@MainActor public final class BrowserLiveFiles {
    private let watcher: LiveFileWatcher
    private let delivery: Task<Void, Never>

    public init(directory: URL, names: [String], changed: @escaping @MainActor @Sendable ([String: String]) -> Void) {
        let (snapshots, continuation) = AsyncStream<[String: String]>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        watcher = LiveFileWatcher(directory: directory, names: names, snapshots: continuation)
        delivery = Task {
            for await snapshot in snapshots {
                guard !Task.isCancelled else { break }
                changed(snapshot)
            }
        }
        watcher.start()
    }

    public func stop() {
        delivery.cancel()
        watcher.stop()
    }

    deinit {
        delivery.cancel()
        watcher.stop()
    }
}

// Mutable state and descriptor ownership are confined to the serial utility queue.
private final class LiveFileWatcher: @unchecked Sendable {
    private static let allowedNames = ["grid.html", "grid.css", "grid.js", "start.html", "start.css", "start.js"]
    private static let maximumFileBytes = 1_048_576

    private let directory: URL
    private let names: [String]
    private let snapshots: AsyncStream<[String: String]>.Continuation
    private let queue = DispatchQueue(label: "HomeScreenWeb.BrowserLiveFiles", qos: .utility)
    private var directorySource: DispatchSourceFileSystemObject?
    private var fileSources: [DispatchSourceFileSystemObject] = []
    private var debounce: DispatchSourceTimer?
    private var previous: [String: String]?
    private var stopped = false

    init(directory: URL, names: [String], snapshots: AsyncStream<[String: String]>.Continuation) {
        self.directory = directory
        let requested = Set(names)
        self.names = Self.allowedNames.filter { requested.contains($0) }
        self.snapshots = snapshots
    }

    func start() {
        queue.async { self.openDirectory() }
    }

    func stop() {
        queue.async { self.close() }
    }

    private func openDirectory() {
        guard !stopped else { return }
        guard directory.isFileURL, !names.isEmpty else {
            publish([:])
            close()
            return
        }
        let descriptor = directory.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else {
            publish([:])
            close()
            return
        }
        guard Self.isTrusted(descriptor, type: S_IFDIR) else {
            Darwin.close(descriptor)
            publish([:])
            close()
            return
        }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in self?.refresh(directory: descriptor) }
        timer.schedule(deadline: .distantFuture)
        timer.activate()
        debounce = timer

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .attrib, .delete, .rename, .revoke], queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self, let events = self.directorySource?.data else { return }
            if events.intersection([.delete, .rename, .revoke]).isEmpty {
                self.scheduleRefresh()
            } else {
                self.publish([:])
                self.close()
            }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.activate()
        directorySource = source
        refresh(directory: descriptor)
    }

    private func scheduleRefresh() {
        debounce?.schedule(deadline: .now() + .milliseconds(90), leeway: .milliseconds(20))
    }

    private func refresh(directory: Int32) {
        guard !stopped else { return }
        fileSources.forEach { $0.cancel() }
        fileSources.removeAll(keepingCapacity: true)
        guard Self.isTrusted(directory, type: S_IFDIR) else {
            publish([:])
            return
        }

        var snapshot: [String: String] = [:]
        for name in names {
            let descriptor = Darwin.openat(directory, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else { continue }
            guard Self.isTrusted(descriptor, type: S_IFREG) else {
                Darwin.close(descriptor)
                continue
            }
            // Watch the opened inode before reading it. The directory watch covers replacements.
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke],
                queue: queue
            )
            source.setEventHandler { [weak self] in self?.scheduleRefresh() }
            source.setCancelHandler { Darwin.close(descriptor) }
            source.activate()
            fileSources.append(source)

            snapshot[name] = Self.read(descriptor)
        }
        publish(snapshot)
    }

    private func publish(_ snapshot: [String: String]) {
        guard snapshot != previous else { return }
        previous = snapshot
        snapshots.yield(snapshot)
    }

    private func close() {
        guard !stopped else { return }
        stopped = true
        debounce?.cancel()
        debounce = nil
        fileSources.forEach { $0.cancel() }
        fileSources.removeAll()
        directorySource?.cancel()
        directorySource = nil
        snapshots.finish()
    }

    private static func isTrusted(_ descriptor: Int32, type: mode_t) -> Bool {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return false }
        let mode = info.st_mode
        return mode & S_IFMT == type
            && info.st_uid == geteuid()
            && mode & (S_IWGRP | S_IWOTH) == 0
    }

    private static func read(_ descriptor: Int32) -> String? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while data.count <= maximumFileBytes {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(descriptor, bytes.baseAddress, min(bytes.count, maximumFileBytes + 1 - data.count))
            }
            if count == 0 { return String(data: data, encoding: .utf8) }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            data.append(contentsOf: buffer.prefix(count))
        }
        return nil
    }
}
#endif
