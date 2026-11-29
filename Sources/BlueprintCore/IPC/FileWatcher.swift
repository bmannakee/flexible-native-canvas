import Foundation
import Darwin

/// Watches a canvas file (and its parent directory to handle atomic write-and-rename edits by agents/editors)
/// and fires `onChange` instantaneously on disk modification.
public final class FileWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.blueprint.filewatcher", qos: .userInteractive)
    private var fileSource: DispatchSourceFileSystemObject?
    private var dirSource: DispatchSourceFileSystemObject?
    private var watchedURL: URL?
    private var lastModDate: Date?
    private var lastFileSize: UInt64?
    private var suppressUntil: Date = .distantPast
    private var debounceWorkItem: DispatchWorkItem?
    private let onChange: @Sendable (URL) -> Void

    public init(onChange: @escaping @Sendable (URL) -> Void) {
        self.onChange = onChange
    }

    public func watch(url: URL) {
        queue.async { [weak self] in
            self?.startWatchingOnQueue(url: url.standardizedFileURL)
        }
    }

    public func stop() {
        queue.async { [weak self] in
            self?.stopOnQueue()
        }
    }

    /// Call immediately before the app itself writes to disk so the watcher ignores its own save.
    public func suppressBriefly(seconds: TimeInterval = 0.4) {
        queue.async { [weak self] in
            self?.suppressUntil = Date().addingTimeInterval(seconds)
            if let url = self?.watchedURL {
                self?.captureMetadata(url: url)
            }
        }
    }

    deinit {
        fileSource?.cancel()
        dirSource?.cancel()
    }

    private func stopOnQueue() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        fileSource?.cancel()
        fileSource = nil
        dirSource?.cancel()
        dirSource = nil
        watchedURL = nil
    }

    private func startWatchingOnQueue(url: URL) {
        stopOnQueue()
        watchedURL = url
        captureMetadata(url: url)

        // Watch parent directory so atomic rename-replaces are caught immediately!
        let parentDir = url.deletingLastPathComponent()
        let dirFD = Darwin.open(parentDir.path, O_EVTONLY)
        if dirFD >= 0 {
            let ds = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: dirFD,
                eventMask: [.write, .rename, .attrib],
                queue: queue
            )
            ds.setEventHandler { [weak self] in
                self?.handleEvent()
            }
            ds.setCancelHandler {
                Darwin.close(dirFD)
            }
            dirSource = ds
            ds.resume()
        }

        attachFileSource(url: url)
    }

    private func attachFileSource(url: URL) {
        fileSource?.cancel()
        fileSource = nil

        let fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let fs = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete, .attrib],
            queue: queue
        )
        fs.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = fs.data
            if flags.contains(.rename) || flags.contains(.delete) {
                // Re-attach to the newly replaced file descriptor
                self.attachFileSource(url: url)
            }
            self.handleEvent()
        }
        fs.setCancelHandler {
            Darwin.close(fd)
        }
        fileSource = fs
        fs.resume()
    }

    private func handleEvent() {
        guard let url = watchedURL else { return }
        if Date() < suppressUntil {
            captureMetadata(url: url)
            return
        }

        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, let currentURL = self.watchedURL else { return }
            guard Date() >= self.suppressUntil else { return }
            if self.hasFileChanged(url: currentURL) {
                self.captureMetadata(url: currentURL)
                self.attachFileSource(url: currentURL)
                self.onChange(currentURL)
            }
        }
        debounceWorkItem = item
        queue.asyncAfter(deadline: .now() + 0.02, execute: item)
    }

    private func captureMetadata(url: URL) {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) {
            lastModDate = attrs[.modificationDate] as? Date
            lastFileSize = attrs[.size] as? UInt64
        }
    }

    private func hasFileChanged(url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return false
        }
        let mod = attrs[.modificationDate] as? Date
        let size = attrs[.size] as? UInt64
        if mod != lastModDate || size != lastFileSize {
            return true
        }
        return false
    }
}
