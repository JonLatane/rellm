import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A file chosen in the photo picker, copied into the app's temporary folder (a video can be large: it is uploaded from
/// disk, never held in memory).
struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .item) { file in
            SentTransferredFile(file.url)
        } importing: { received in
            // One folder per file, so the name the server stores is the file's own.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("uploads", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: destination)
            return PickedFile(url: destination)
        }
    }
}

/// Uploads files to the signed-in account's server, one at a time, large ones in chunks (`ChunkedUpload`).
@MainActor
final class MediaUploader: ObservableObject {
    enum State: Equatable {
        case idle
        /// `fraction` is 0...1 across the whole batch.
        case uploading(name: String, remaining: Int, fraction: Double)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private let session: NativeSession

    init(session: NativeSession) { self.session = session }

    /// Uploads `files` as `account`; returns how many went up. Each file is deleted from the temporary folder afterwards
    /// when `removeAfter`.
    @discardableResult
    func upload(_ files: [URL], as account: RellmAccount, removeAfter: Bool) async -> Int {
        await uploadReturningIds(files, as: account, removeAfter: removeAfter).count
    }

    /// The same, answering the IDs the server gave the uploaded files (`POST /media` replies with the new media's ID), so a
    /// caller can pick out exactly *its* uploads from a library other devices may be adding to.
    func uploadReturningIds(_ files: [URL], as account: RellmAccount, removeAfter: Bool) async -> [String] {
        guard let endpoint = ServerEndpoint(account.host) else {
            state = .failed("That server's address isn't valid.")
            return []
        }
        var uploaded: [String] = []
        let progress = UploadProgress(sizes: files.map { file in
            ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
        })
        for (offset, file) in files.enumerated() {
            state = .uploading(name: file.lastPathComponent, remaining: files.count - offset, fraction: progress.fraction(fileIndex: offset, sent: 0))
            defer { if removeAfter { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
            do {
                let id = try await upload(file, as: account, to: endpoint) { [weak self] sent in
                    Task { @MainActor in
                        guard let self, case .uploading(let name, let remaining, let shown) = self.state else { return }
                        let fraction = max(shown, progress.fraction(fileIndex: offset, sent: sent))
                        self.state = .uploading(name: name, remaining: remaining, fraction: fraction)
                    }
                }
                if !id.isEmpty { uploaded.append(id) }
            } catch let refused as ChunkedUpload.Refused {
                state = .failed(refused.message)
                return uploaded
            } catch {
                state = .failed("The upload didn't finish. Check your connection and try again.")
                return uploaded
            }
        }
        state = .idle
        return uploaded
    }

    /// Sends one file and answers its media ID. `report` hears how many of its bytes are there.
    private func upload(
        _ file: URL, as account: RellmAccount, to endpoint: ServerEndpoint, report: @escaping @Sendable (Int64) -> Void
    ) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let fileBytes = Int64(try handle.seekToEnd())
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let key = UUID().uuidString
        var underway: ChunkedUpload.Started?
        do {
            return try await ChunkedUpload.run(fileBytes: fileBytes, started: { underway = $0 }) { step in
                let token: String
                do {
                    token = try await session.accounts.accessToken(for: account.id)
                } catch is AccountError {
                    throw ChunkedUpload.Refused(message: "Sign in again to upload.")
                } catch {
                    try Task.checkCancellation()
                    return .unanswered
                }
                guard let request = MediaUpload.request(
                    step, endpoint: endpoint, token: token, filename: file.lastPathComponent, contentType: type, fileBytes: fileBytes, key: key
                ) else { throw ChunkedUpload.Refused(message: "Sign in again to upload.") }
                let watcher = UploadWatcher { report(ChunkedUpload.bytesSent(step, fileBytes: fileBytes, sent: $0)) }
                let chunk = try Self.chunk(of: handle, step: step, fileBytes: fileBytes)
                do {
                    let (body, response) = step == .whole
                        ? try await URLSession.shared.upload(for: request, fromFile: file, delegate: watcher)
                        : try await URLSession.shared.upload(for: request, from: chunk, delegate: watcher)
                    guard let status = (response as? HTTPURLResponse)?.statusCode else { return .unanswered }
                    if status == 401 { await session.accounts.refreshAfterRejection(account.id) }
                    return .answered(status: status, body: String(data: body, encoding: .utf8) ?? "")
                } catch let error as URLError where error.code != .cancelled {
                    return .unanswered
                }
            }
        } catch {
            if let underway { cancel(underway, as: account, on: endpoint) }
            throw error
        }
    }

    /// The bytes a step sends; none for one that only asks something.
    private static func chunk(of handle: FileHandle, step: ChunkedUpload.Step, fileBytes: Int64) throws -> Data {
        guard case .chunk(let started, let number) = step else { return Data() }
        let range = ChunkedUpload.range(started, fileBytes: fileBytes, number: number)
        try handle.seek(toOffset: UInt64(range.lowerBound))
        return try handle.read(upToCount: Int(range.upperBound - range.lowerBound)) ?? Data()
    }

    /// Best effort, in a task of its own (the upload's may be what was canceled): the server sweeps up by itself in the end.
    private func cancel(_ upload: ChunkedUpload.Started, as account: RellmAccount, on endpoint: ServerEndpoint) {
        let accounts = session.accounts
        Task {
            guard let token = try? await accounts.accessToken(for: account.id),
                  let request = MediaUpload.cancelRequest(upload, endpoint: endpoint, token: token) else { return }
            _ = try? await URLSession.shared.data(for: request)
        }
    }

    func clear() { state = .idle }
}

/// Reports how many bytes of an upload have gone out (the per-task delegate of `URLSession.upload`).
private final class UploadWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Int64) -> Void
    init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        report(totalBytesSent)
    }
}

/// A determinate progress bar for the uploader's current state ("Uploading photo.jpg (+2 more) · 42%"); nothing when idle.
struct UploadStatusView: View {
    @ObservedObject var uploader: MediaUploader

    var body: some View {
        switch uploader.state {
        case .idle:
            EmptyView()
        case .uploading(let name, let remaining, let fraction):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: fraction)
                HStack {
                    Text("Uploading \(name)\(remaining > 1 ? " (+\(remaining - 1) more)" : "")")
                        .lineLimit(1)
                    Spacer()
                    Text(UploadProgress.percent(fraction)).monospacedDigit()
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Uploading \(name)")
            .accessibilityValue(UploadProgress.percent(fraction))
        case .failed:
            // In the page's error card (`reportsUploadFailure`).
            EmptyView()
        }
    }
}

extension View {
    /// Shows why an upload failed in the page's (or sheet's) error card.
    func reportsUploadFailure(of uploader: MediaUploader) -> some View { modifier(UploadFailureReporter(uploader: uploader)) }
}

private struct UploadFailureReporter: ViewModifier {
    @ObservedObject var uploader: MediaUploader

    func body(content: Content) -> some View { content.reportsError(failure, onDismiss: { uploader.clear() }) }

    private var failure: String? {
        if case .failed(let reason) = uploader.state { return reason }
        return nil
    }
}

/// What My Media lists: the account's own files, or the ones (of any server) it has starred or saved.
private enum MyMediaTab: Hashable {
    case own, marked(Mark)
}

/// The signed-in reader's own media: what they've uploaded, with its storage use, an upload button, and each item's
/// details and delete; and what they have starred and saved. For one account at a time (a chip row picks which when there are several).
struct MyMediaView: View {
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @StateObject private var uploader = UploaderHolder()
    @State private var accountId: String?
    @State private var tab = MyMediaTab.own
    @State private var picks: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var deleteFailed = false
    /// How many of the photos/videos just picked couldn't be copied out of the picker (and so aren't in the batch).
    @State private var skippedPicks = 0
    /// Files chosen but not uploaded yet: uploads are public, so the reader confirms first.
    @State private var pending: PendingUpload?
    /// Photos are being copied for upload (before the reader has been asked to confirm).
    @State private var staging = false
    @Environment(\.barInset) private var barInset

    init(accountId: String? = nil) { _accountId = State(initialValue: accountId) }

    struct PendingUpload: Identifiable {
        let id = UUID()
        var files: [URL]
        var removeAfter: Bool
        /// The account the files were picked for: what is confirmed and uploaded is for it, whichever account is shown by then.
        var accountId: String
    }

    var body: some View {
        let accounts = session.mediaAccounts
        if let account = accounts.first(where: { $0.id == accountId }) ?? accounts.first {
            content(account: account, accounts: accounts)
        } else {
            ContentUnavailableView("Sign in to see your media", systemImage: "person.crop.circle")
        }
    }

    private func content(account: RellmAccount, accounts: [RellmAccount]) -> some View {
        let model = holder.model(session: session, account: account)
        let upload = uploader.uploader(session: session)
        let details = holder.details(session: session)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if accounts.count > 1 { accountPicker(account: account, accounts: accounts) }
                Picker("Show", selection: $tab) {
                    Text("My Media").tag(MyMediaTab.own)
                    Text("Starred").tag(MyMediaTab.marked(.star))
                    Text("Saved").tag(MyMediaTab.marked(.save))
                }
                .pickerStyle(.segmented)
                .blocksTabSwipe()
                .padding(.horizontal, 12)
                if tab == .own {
                    StorageMeterSection(account: account, details: details)
                    UploadSection(uploader: upload, picks: $picks, importing: $importing, busy: staging || pending != nil)
                }
                Picker("Kind", selection: Binding(get: { model.kindFilter }, set: { model.kindFilter = $0; Task { await model.reload() } })) {
                    Text("All").tag(MediaKind?.none)
                    Text("Video").tag(MediaKind?.some(.video))
                    Text("Audio").tag(MediaKind?.some(.audio))
                    Text("Images").tag(MediaKind?.some(.image))
                }
                .pickerStyle(.segmented)
                .blocksTabSwipe()
                .padding(.horizontal, 12)
                if case .marked(let mark) = tab {
                    MarkedMediaList(model: session.starredModel, account: account, mark: mark, kind: model.kindFilter).id(account.id)
                } else {
                    // Keyed by account: switching accounts swaps the model, and the new list has to load on its own.
                    MediaListContent(model: model, onEdited: { Task { await details.load(account) } }) { item in
                        MediaManagement(delete: {
                            deleteFailed = false
                            Task {
                                if await model.delete(item) { await details.load(account) } else { deleteFailed = true }
                            }
                        })
                    }
                    .id(account.id)
                }
            }
            .padding(.top, 4)
        }
        .reportsScroll()
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable {
            if tab != .own { return await Task { await session.starredModel.refresh() }.value }
            await model.reload()
            await details.load(account)
        }
        .environment(\.mediaAuthorizer, session.mediaAuthorizer(for: account))
        .task(id: account.id) {
            // A server's non-active account has no shared media token: this account's own is kept fresh while it is shown.
            session.pinMediaAccount(account.id)
            await details.load(account)
            // Held until the account changes or the page goes away (the sleep is cancelled), then released.
            try? await Task.sleep(for: .seconds(60 * 60 * 24 * 365))
            session.unpinMediaAccount(account.id)
        }
        .alert(
            skippedPicks == 1 ? "1 item couldn't be added" : "\(skippedPicks) items couldn't be added",
            isPresented: Binding(get: { skippedPicks > 0 && pending == nil }, set: { if !$0 { skippedPicks = 0 } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("They couldn't be read from your photo library, so they weren't uploaded. Try picking them again.")
        }
        .reportsError(deleteFailed ? "Couldn't delete it. Check your connection and try again. It's still in your media." : nil, onDismiss: { deleteFailed = false })
        // Files picked for one account are never confirmed or uploaded as another.
        .onChange(of: account.id) { _, _ in cancelPending() }
        .confirmationDialog(
            "Upload as \(uploadTargetName(accounts, pending, fallback: account))?",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { cancelPending() } }),
            titleVisibility: .visible, presenting: pending
        ) { batch in
            Button("Upload \(batch.files.count == 1 ? "1 file" : "\(batch.files.count) files")") {
                pending = nil
                // The account the files were picked for (gone: nothing is uploaded, and the copies are dropped).
                guard let target = accounts.first(where: { $0.id == batch.accountId }) else {
                    if batch.removeAfter { batch.files.forEach { try? FileManager.default.removeItem(at: $0.deletingLastPathComponent()) } }
                    return
                }
                Task {
                    let scoped = batch.removeAfter ? [] : batch.files.filter { $0.startAccessingSecurityScopedResource() }
                    defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
                    if await upload.upload(batch.files, as: target, removeAfter: batch.removeAfter) > 0 {
                        if target.id == account.id { await model.reload() }
                        await details.load(target)
                    }
                }
            }
            Button("Cancel", role: .cancel) { cancelPending() }
        } message: { batch in
            Text("Uploads are public: anyone with the link can see them, and they count against the storage of \(uploadTargetName(accounts, batch, fallback: account)).")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .movie, .image, .item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            // The security-scoped access is taken again when the upload starts, after the reader confirms.
            cancelPending()
            pending = PendingUpload(files: urls, removeAfter: false, accountId: account.id)
        }
        .onChange(of: picks) { _, items in
            guard !items.isEmpty, !staging else { return }
            staging = true
            let pickedFor = account.id
            Task {
                defer { staging = false }
                var files: [URL] = []
                var skipped = 0
                for item in items {
                    if let file = try? await item.loadTransferable(type: PickedFile.self) { files.append(file.url) } else { skipped += 1 }
                }
                picks = []
                skippedPicks = skipped
                if !files.isEmpty {
                    // The reader switched accounts while the files were being copied: they were picked for another account's
                    // page, so they are dropped rather than offered over this one.
                    let shown = session.mediaAccounts.first(where: { $0.id == accountId }) ?? session.mediaAccounts.first
                    guard shown?.id == pickedFor else {
                        files.forEach { try? FileManager.default.removeItem(at: $0.deletingLastPathComponent()) }
                        return
                    }
                    // Only one batch waits for confirmation; copies of an earlier one that is still waiting go.
                    cancelPending()
                    pending = PendingUpload(files: files, removeAfter: true, accountId: pickedFor)
                }
            }
        }
    }

    /// "@name on host" for the account a batch was picked for: the account is named, not just its server, since two accounts on
    /// one server read alike otherwise.
    private func uploadTargetName(_ accounts: [RellmAccount], _ batch: PendingUpload?, fallback: RellmAccount) -> String {
        let target = accounts.first { $0.id == batch?.accountId } ?? fallback
        return "@\(target.username) on \(target.host)"
    }

    /// Dropping a batch the reader didn't confirm: its copies in the temporary folder go.
    private func cancelPending() {
        if let batch = pending, batch.removeAfter {
            batch.files.forEach { try? FileManager.default.removeItem(at: $0.deletingLastPathComponent()) }
        }
        pending = nil
    }

    private func accountPicker(account: RellmAccount, accounts: [RellmAccount]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(accounts) { other in
                    Button {
                        accountId = other.id
                    } label: {
                        Text("\(other.shownName) · \(other.host)").font(.subheadline)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(other.id == account.id ? Color.accentColor.opacity(0.2) : Color(.secondarySystemBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
        }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var models: [String: MediaModel] = [:]
        private var detailsModel: AccountDetailsModel?
        func model(session: NativeSession, account: RellmAccount) -> MediaModel {
            if let existing = models[account.id] { return existing }
            let model = MediaModel(session: session, kind: nil, owner: .init(host: account.host, userId: account.userId, accountId: account.id))
            models[account.id] = model
            return model
        }
        func details(session: NativeSession) -> AccountDetailsModel {
            if let detailsModel { return detailsModel }
            let made = AccountDetailsModel(session: session)
            detailsModel = made
            return made
        }
    }

    @MainActor
    final class UploaderHolder: ObservableObject {
        private var created: MediaUploader?
        func uploader(session: NativeSession) -> MediaUploader {
            if let created { return created }
            let made = MediaUploader(session: session)
            created = made
            return made
        }
    }
}

/// The media an account has starred or saved, latest first.
private struct MarkedMediaList: View {
    @ObservedObject var model: StarredModel
    let account: RellmAccount
    let mark: Mark
    let kind: MediaKind?
    @State private var arrivals = Arrivals()

    var body: some View {
        let list = model.accountLists(mark).first { $0.accountId == account.id }
        let media = (list?.items ?? []).filter(\.isMedia) + (list?.olderMedia ?? [])
        let _ = arrivals.note(media.map(\.id), of: StarredModel.AccountList.id(mark, account.id))
        let items = media.filter { item in
            // (What an item only named here is, is known once it has been read.)
            guard let kind, case .media(let media) = model.detail(item) else { return true }
            return media.kind == kind
        }
        LazyVStack(spacing: 12) {
            ForEach(items) { MarkedItemRow(model: model, mark: mark, item: $0).arriving(arrivals, $0.id) }
            if let list, list.failed {
                HStack {
                    Label("Couldn't load these.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry") { Task { await model.retry(list.id) } }
                }
            } else if let list, list.loading || !list.loaded {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if items.isEmpty {
                ContentUnavailableView(
                    mark == .star ? "Nothing starred yet" : "Nothing saved yet", systemImage: mark == .star ? "star" : "bookmark",
                    description: Text("\(mark == .star ? "Star" : "Save") a video, track or image anywhere to find it here."))
            }
        }
        .animatedReorder(items.map(\.id))
        .padding(.horizontal, 12)
    }
}

/// The storage meter of one account, redrawing as its details load.
private struct StorageMeterSection: View {
    let account: RellmAccount
    @ObservedObject var details: AccountDetailsModel

    var body: some View {
        StorageMeter(details: details.details[account.id], loading: details.loading.contains(account.id))
            .padding(.horizontal, 12)
    }
}

/// The upload buttons and what the uploader is doing, redrawing as it goes.
private struct UploadSection: View {
    @ObservedObject var uploader: MediaUploader
    @Binding var picks: [PhotosPickerItem]
    @Binding var importing: Bool
    /// Another selection is being copied or is waiting for the reader to confirm it.
    let busy: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PhotosPicker(selection: $picks, maxSelectionCount: 10, matching: .any(of: [.images, .videos])) {
                    Label("Photos & Videos", systemImage: "photo.on.rectangle.angled")
                }
                .brandProminent()
                Button { importing = true } label: { Label("Files", systemImage: "folder") }
                    .buttonStyle(.bordered)
            }
            .disabled(isUploading || busy)
            UploadStatusView(uploader: uploader)
        }
        .padding(.horizontal, 12)
        .reportsUploadFailure(of: uploader)
    }

    private var isUploading: Bool {
        if case .uploading = uploader.state { return true }
        return false
    }
}

/// "512 MB of 1 GB used", with a bar when there's a limit.
struct StorageMeter: View {
    let details: AccountDetails?
    let loading: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Media storage", systemImage: "externaldrive").font(.subheadline.weight(.semibold))
                Spacer()
                if loading && details == nil { ProgressView() }
            }
            if let fraction = details?.storageFraction {
                ProgressView(value: fraction).tint(fraction > 0.9 ? .red : theme.anchor)
            }
            if let text = details?.storageText {
                Text(text).font(.footnote).foregroundStyle(.secondary)
            } else if details?.failed.contains("storage") == true {
                Text("Couldn't load your storage use.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}
