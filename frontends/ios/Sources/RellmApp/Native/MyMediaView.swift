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

/// Uploads files to the signed-in account's server (`POST /media`), one at a time.
@MainActor
final class MediaUploader: ObservableObject {
    enum State: Equatable {
        case idle
        case uploading(name: String, remaining: Int)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private let session: NativeSession

    init(session: NativeSession) { self.session = session }

    /// Uploads `files` as `account`; returns how many went up. Each file is deleted from the temporary folder afterwards
    /// when `removeAfter`.
    @discardableResult
    func upload(_ files: [URL], as account: RellmAccount, removeAfter: Bool) async -> Int {
        guard let endpoint = ServerEndpoint(account.host) else {
            state = .failed("That server's address isn't valid.")
            return 0
        }
        var uploaded = 0
        for (offset, file) in files.enumerated() {
            state = .uploading(name: file.lastPathComponent, remaining: files.count - offset)
            defer { if removeAfter { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
            do {
                let token = try await session.accounts.accessToken(for: account.id)
                let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                guard let request = MediaUpload.request(endpoint: endpoint, token: token, filename: file.lastPathComponent, contentType: type) else {
                    state = .failed("Sign in again to upload.")
                    return uploaded
                }
                let (body, response) = try await URLSession.shared.upload(for: request, fromFile: file)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status) else {
                    state = .failed(MediaUpload.failureMessage(status: status, body: String(data: body, encoding: .utf8) ?? ""))
                    return uploaded
                }
                uploaded += 1
            } catch {
                state = .failed("The upload didn't finish. Check your connection and try again.")
                return uploaded
            }
        }
        state = .idle
        return uploaded
    }

    func clear() { state = .idle }
}

/// The signed-in reader's own media: what they've uploaded, with its storage use, an upload button, and each item's
/// details and delete. For one account at a time (a chip row picks which when there are several).
struct MyMediaView: View {
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @StateObject private var uploader = UploaderHolder()
    @State private var accountId: String?
    @State private var picks: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var editing: MediaItem?
    @State private var deleting: MediaItem?
    @Environment(\.barInset) private var barInset

    var body: some View {
        let accounts = session.rellmAccounts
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
                storage(account: account, details: details)
                uploadControls(account: account, model: model, uploader: upload, details: details)
                Picker("Kind", selection: Binding(get: { model.kindFilter }, set: { model.kindFilter = $0; Task { await model.reload() } })) {
                    Text("All").tag(MediaKind?.none)
                    Text("Video").tag(MediaKind?.some(.video))
                    Text("Audio").tag(MediaKind?.some(.audio))
                    Text("Images").tag(MediaKind?.some(.image))
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                MediaListContent(model: model) { item in
                    MediaManagement(rename: { editing = item }, delete: { deleting = item })
                }
            }
            .padding(.top, 4)
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable {
            await model.reload()
            await details.load(account)
        }
        .task(id: account.id) { await details.load(account) }
        .confirmationDialog(
            "Delete this?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible,
            presenting: deleting
        ) { item in
            Button("Delete \"\(item.title)\"", role: .destructive) {
                Task {
                    if await model.delete(item) { await details.load(account) }
                }
            }
        } message: { _ in
            Text("It's removed from your storage and from anything that shows it. This can't be undone.")
        }
        .sheet(item: $editing) { item in
            EditMediaSheet(item: item) { name, description in await model.rename(item, name: name, description: description) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .movie, .image, .item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            Task {
                let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
                defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
                if await upload.upload(urls, as: account, removeAfter: false) > 0 {
                    await model.reload()
                    await details.load(account)
                }
            }
        }
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var files: [URL] = []
                for item in items {
                    if let file = try? await item.loadTransferable(type: PickedFile.self) { files.append(file.url) }
                }
                picks = []
                if await upload.upload(files, as: account, removeAfter: true) > 0 {
                    await model.reload()
                    await details.load(account)
                }
            }
        }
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

    private func storage(account: RellmAccount, details: AccountDetailsModel) -> some View {
        StorageMeter(details: details.details[account.id], loading: details.loading.contains(account.id))
            .padding(.horizontal, 12)
    }

    private func uploadControls(account: RellmAccount, model: MediaModel, uploader: MediaUploader, details: AccountDetailsModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PhotosPicker(selection: $picks, maxSelectionCount: 10, matching: .any(of: [.images, .videos])) {
                    Label("Photos & Videos", systemImage: "photo.on.rectangle.angled")
                }
                .buttonStyle(.borderedProminent)
                Button { importing = true } label: { Label("Files", systemImage: "folder") }
                    .buttonStyle(.bordered)
            }
            .disabled(isUploading(uploader))
            switch uploader.state {
            case .idle: EmptyView()
            case .uploading(let name, let remaining):
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Uploading \(name)\(remaining > 1 ? " (+\(remaining - 1) more)" : "")…").font(.footnote).lineLimit(1)
                }
            case .failed(let message):
                HStack {
                    Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
                    Spacer()
                    Button("OK") { uploader.clear() }.font(.footnote)
                }
            }
        }
        .padding(.horizontal, 12)
    }

    private func isUploading(_ uploader: MediaUploader) -> Bool {
        if case .uploading = uploader.state { return true }
        return false
    }

    @MainActor
    final class Holder: ObservableObject {
        private var models: [String: MediaModel] = [:]
        private var detailsModel: AccountDetailsModel?
        func model(session: NativeSession, account: RellmAccount) -> MediaModel {
            if let existing = models[account.id] { return existing }
            let model = MediaModel(session: session, kind: nil, owner: .init(host: account.host, userId: account.userId))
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
                ProgressView(value: fraction).tint(fraction > 0.9 ? .red : theme.accent)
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

/// Edit a media item's name and description.
struct EditMediaSheet: View {
    let item: MediaItem
    let save: (String, String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var description: String
    @State private var saving = false
    @State private var failed = false

    init(item: MediaItem, save: @escaping (String, String) async -> Bool) {
        self.item = item
        self.save = save
        _name = State(initialValue: item.name ?? "")
        _description = State(initialValue: item.description ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("Name", text: $name) }
                Section("Description") { TextField("Description", text: $description, axis: .vertical).lineLimit(3...8) }
                if failed { Section { Label("Couldn't save. Try again.", systemImage: "exclamationmark.triangle").foregroundStyle(.red) } }
            }
            .navigationTitle("Edit Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        failed = false
                        Task {
                            if await save(name.trimmingCharacters(in: .whitespacesAndNewlines), description) { dismiss() } else { failed = true }
                            saving = false
                        }
                    }
                    .disabled(saving)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
