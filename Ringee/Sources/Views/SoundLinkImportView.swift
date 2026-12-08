import SwiftUI

/// 링크로 사운드 추가 (디자인 S-A). 유튜브 링크나 mp3 · m4a · wav 주소에서 소리를 불러와 구간 선택(S-B)으로 넘어간다.
struct SoundLinkImportView: View {
    /// 구간 선택에서 저장을 마치면 부른다.
    let onSaved: (CustomSound) -> Void

    @State private var link = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loaded: LoadedAudio?
    @FocusState private var isFieldFocused: Bool

    private let importer = SoundImporter()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SoundFormSectionHeader("링크")

                TextField("유튜브 또는 오디오 파일 링크", text: $link)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($isFieldFocused)
                    .onSubmit(load)
                    .soundFormCard()
                    .disabled(isLoading)

                VStack(alignment: .leading, spacing: 6) {
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                    Text("유튜브 링크나 mp3 · m4a · wav 파일 주소를 붙여 넣으세요. 불러온 소리는 이 기기에만 저장돼요.")
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)
                .padding(.horizontal, 20)
                .padding(.top, 7)

                Button(action: load) {
                    ZStack {
                        Text("불러오기")
                            .opacity(isLoading ? 0 : 1)
                        if isLoading {
                            ProgressView()
                                .tint(.white)
                        }
                    }
                    .font(.body.weight(.medium))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .allowsHitTesting(!isLoading) // 불러오는 동안에도 파란 버튼 안에 진행 표시를 보여 준다
                .padding(.top, 24)
                .accessibilityLabel(isLoading ? "불러오는 중" : "불러오기")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(.systemGroupedBackground))
        .navigationTitle("링크로 추가")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $loaded) { audio in
            SoundClipEditorView(audio: audio, onSaved: onSaved)
        }
        .onChange(of: link) { errorMessage = nil }
        .task { prefillForDesignCheck() }
    }

    private var trimmedLink: String {
        link.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func load() {
        guard !isLoading else { return }
        guard !trimmedLink.isEmpty else {
            errorMessage = SoundImportError.unsupported.errorDescription
            return
        }
        isFieldFocused = false
        errorMessage = nil
        isLoading = true
        let text = trimmedLink
        Task {
            defer { isLoading = false }
            do {
                loaded = try await importer.load(text)
            } catch {
                errorMessage = SoundImportError.from(error).errorDescription
            }
        }
    }

    private func prefillForDesignCheck() {
        #if DEBUG
        // `-soundDesignCheckLink <주소>` 로 실행하면 링크를 채워 두고, `-soundDesignCheckAutoLoad YES` 면 바로 불러온다.
        if link.isEmpty, let prefill = UserDefaults.standard.string(forKey: "soundDesignCheckLink") {
            link = prefill
            if UserDefaults.standard.bool(forKey: "soundDesignCheckAutoLoad") { load() }
        }
        #endif
    }
}

/// S-A · S-B 의 섹션 머리글 (13pt secondary)
struct SoundFormSectionHeader: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.bottom, 7)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// 흰 둥근 카드 (26pt 모서리) 안의 한 줄 입력
    func soundFormCard() -> some View {
        font(.body)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26))
    }
}
