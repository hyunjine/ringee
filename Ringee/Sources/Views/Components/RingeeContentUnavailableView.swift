import SwiftUI

/// 빈 상태 안내 (디자인 `Ringee/Content Unavailable`).
/// 시스템 `ContentUnavailableView` 는 설명 글꼴이 디자인(15pt Regular)과 달라 직접 그린다.
/// - 심볼: 48pt, secondary
/// - 제목: Title2 Bold (22pt), primary
/// - 설명: Subheadline Regular (15pt), secondary
/// - 간격: 심볼 ↔ 텍스트 16pt, 제목 ↔ 설명 6pt, 텍스트 ↔ 버튼 16pt
struct RingeeContentUnavailableView<Actions: View>: View {
    let title: String
    let systemImage: String
    let description: String?
    let actions: Actions

    init(
        _ title: String,
        systemImage: String,
        description: String? = nil,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(title)
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                if let description {
                    Text(description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            actions
        }
    }
}

extension RingeeContentUnavailableView where Actions == EmptyView {
    init(_ title: String, systemImage: String, description: String? = nil) {
        self.init(title, systemImage: systemImage, description: description) { EmptyView() }
    }
}

#Preview {
    RingeeContentUnavailableView("알람 없음", systemImage: "alarm", description: "오른쪽 위 + 버튼으로 사무실 알람을 추가해 보세요.") {
        Button("설정 열기") {}
            .buttonStyle(.glassProminent)
    }
    .padding()
}
