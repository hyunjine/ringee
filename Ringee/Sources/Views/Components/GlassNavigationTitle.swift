import SwiftUI

/// 내비게이션 바 가운데 제목을 Liquid Glass 캡슐로 감싼 라벨 (디자인 `Navigation Bar / Title`).
/// 17pt Medium 제목을 좌우 20pt 여백 · 높이 44pt 의 캡슐 글래스 위에 올린다.
/// 직접 쓰기보다 `glassNavigationTitle(_:)` 수정자로 붙인다.
struct GlassNavigationTitle: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: 200)
            .fixedSize()
            .padding(.horizontal, 20)
            .frame(height: 44)
            .glassEffect(.regular, in: .capsule)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// 인라인 내비게이션 제목을 Liquid Glass 캡슐 안에 보여 준다.
    /// `navigationTitle` 도 함께 설정하므로 뒤로 가기 메뉴 · 접근성 등에는 그대로 제목이 쓰인다.
    func glassNavigationTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    GlassNavigationTitle(title)
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}

#Preview {
    NavigationStack {
        List {
            Text("행")
        }
        .glassNavigationTitle("알람")
    }
}
