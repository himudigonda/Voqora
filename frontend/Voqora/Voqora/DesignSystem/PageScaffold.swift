import SwiftUI

struct PageBackAction {
    let title: String
    let action: () -> Void
}

struct PageScaffold<Accessory: View, Tabs: View, Content: View>: View {
    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme
    @Environment(\.pageHub) private var pageHub

    let title: String
    let subtitle: String?
    let scrolls: Bool
    let accessory: Accessory
    let tabs: Tabs
    let content: Content
    var back: PageBackAction?
    var collapseWidth: CGFloat?

    init(
        title: String,
        subtitle: String? = nil,
        scrolls: Bool = true,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder tabs: () -> Tabs,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.scrolls = scrolls
        self.accessory = accessory()
        self.tabs = tabs()
        self.content = content()
    }

    var body: some View {
        if let collapseWidth {
            GeometryReader { proxy in
                if proxy.size.width < collapseWidth {
                    scrollingPage
                        .environment(\.pageCollapsed, true)
                } else {
                    fixedPage
                }
            }
        } else if scrolls {
            scrollingPage
        } else {
            fixedPage
        }
    }

    private var scrollingPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                header
                content
            }
            .frame(maxWidth: Theme.Space.pageMaxWidth, alignment: .leading)
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.top, Self.topInset)
            .padding(.bottom, Theme.Space.gutter)
            .frame(maxWidth: .infinity)
        }
    }

    private var fixedPage: some View {
        VStack(alignment: .leading, spacing: Theme.Space.section) {
            header
                .padding(.horizontal, Theme.Space.gutter)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: Theme.Space.pageMaxWidth, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, Self.topInset)
        .frame(maxWidth: .infinity, minHeight: 0, idealHeight: 0, maxHeight: .infinity)
    }

    func scrollsWhenNarrower(than width: CGFloat) -> Self {
        var copy = self
        copy.collapseWidth = width
        return copy
    }

    func backButton(_ title: String, action: @escaping () -> Void) -> Self {
        var copy = self
        copy.back = PageBackAction(title: title, action: action)
        return copy
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Space.item + 4) {
            if let back {
                Button(action: back.action) {
                    Label(back.title, systemImage: "chevron.left")
                }
                .buttonStyle(.voqoraText)
                .padding(.leading, -12)
                .accessibilityLabel("Back to \(back.title)")
            }
            ViewThatFits(in: .horizontal) {
                titleBlock(accessoryInline: true)
                titleBlock(accessoryInline: false)
            }
            tabs
        }
    }

    private func titleBlock(accessoryInline: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.item + 4) {
            VStack(alignment: .leading, spacing: 6) {
                if accessoryInline {
                    HStack(alignment: .top, spacing: Theme.Space.card) {
                        titleText
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: Theme.Space.card)
                        accessory
                    }
                } else {
                    titleText
                }
                if pageHub == nil {
                    subtitleText
                    if !accessoryInline {
                        accessory
                            .padding(.top, Theme.Space.item - 6)
                    }
                }
            }
            if let pageHub {
                PageHubTabs(hub: pageHub)
                subtitleText
                if !accessoryInline {
                    accessory
                }
            }
        }
    }

    private var titleText: some View {
        Text(pageHub?.title ?? title)
            .font(vm.font(.display))
            .foregroundStyle(theme.onSurface)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var subtitleText: some View {
        if let subtitle {
            Text(subtitle)
                .font(vm.font(.body))
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }

    private static var topInset: CGFloat {
        28
    }
}

extension EnvironmentValues {
    @Entry var pageCollapsed = false
}

extension PageScaffold where Tabs == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        scrolls: Bool = true,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title: title, subtitle: subtitle, scrolls: scrolls, accessory: accessory, tabs: { EmptyView() }, content: content)
    }
}

extension PageScaffold where Accessory == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        scrolls: Bool = true,
        tabs: Tabs,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title: title, subtitle: subtitle, scrolls: scrolls, accessory: { EmptyView() }, tabs: { tabs }, content: content)
    }
}

extension PageScaffold where Accessory == EmptyView, Tabs == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        scrolls: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title: title, subtitle: subtitle, scrolls: scrolls, accessory: { EmptyView() }, tabs: { EmptyView() }, content: content)
    }
}

private struct PageHubTabs: View {
    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme
    let hub: PageHub

    var body: some View {
        let selected = hub.selectedKey(for: vm.selectedTab)
        HStack(spacing: Theme.Space.card) {
            ForEach(hub.entries) { entry in
                PageHubTab(title: entry.title, systemImage: entry.systemImage, isSelected: entry.tab == selected) {
                    vm.selectedTab = entry.tab
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottom) {
            Rectangle()
                .fill(theme.outlineVariant)
                .frame(height: 1)
        }
    }
}

private struct PageHubTab: View {
    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme
    @State private var isHovering = false

    let title: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(vm.font(.label))
            }
            .foregroundStyle(isSelected || isHovering ? theme.onSurface : theme.onSurfaceVariant)
            .animation(Theme.Motion.hover, value: isHovering)
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(theme.primary)
                    .frame(height: 2)
                    .opacity(isSelected ? 1 : 0)
            }
            .animation(Theme.Motion.selection, value: isSelected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension DesignTokens.FontRole {
    static let scaffoldTitle = Self(size: 26, weight: .bold)
    static let scaffoldSubtitle = Self(size: 13, weight: .regular)
}
