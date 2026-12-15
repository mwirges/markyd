import AppKit
import MarkydCore
import SwiftUI

/// Full-window Liquid Glass presentation stage rendering `---`-delimited (or heading-split)
/// Markdown slide decks with a frosted slide card, progress bar, keyboard navigation, and speaker notes.
@MainActor
public struct PresentationStageView: View {
    public let deck: SlideDeckDescriptor
    public let currentIndex: Int
    public let showSpeakerNotes: Bool
    public let sourceURL: URL
    public let renderOptions: RenderOptions
    public let resolvedAppearance: String
    public let webEnvironment: WebEnvironment
    public let onNext: () -> Void
    public let onPrevious: () -> Void
    public let onGoToSlide: (Int) -> Void
    public let onToggleNotes: () -> Void
    public let onExit: () -> Void

    @State private var slideController: WebDocumentController?
    @State private var keyMonitor: Any?

    public init(
        deck: SlideDeckDescriptor,
        currentIndex: Int,
        showSpeakerNotes: Bool,
        sourceURL: URL,
        renderOptions: RenderOptions,
        resolvedAppearance: String,
        webEnvironment: WebEnvironment,
        onNext: @escaping () -> Void,
        onPrevious: @escaping () -> Void,
        onGoToSlide: @escaping (Int) -> Void = { _ in },
        onToggleNotes: @escaping () -> Void,
        onExit: @escaping () -> Void
    ) {
        self.deck = deck
        self.currentIndex = currentIndex
        self.showSpeakerNotes = showSpeakerNotes
        self.sourceURL = sourceURL
        self.renderOptions = renderOptions
        self.resolvedAppearance = resolvedAppearance
        self.webEnvironment = webEnvironment
        self.onNext = onNext
        self.onPrevious = onPrevious
        self.onGoToSlide = onGoToSlide
        self.onToggleNotes = onToggleNotes
        self.onExit = onExit
    }

    private var activeSlide: SlideDescriptor? {
        guard deck.slides.indices.contains(currentIndex) else { return nil }
        return deck.slides[currentIndex]
    }

    private var progressFraction: Double {
        guard !deck.slides.isEmpty else { return 0 }
        return Double(currentIndex + 1) / Double(deck.slides.count)
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 12) {
                headerProgressRow

                if let slideController {
                    MarkdownWebView(controller: slideController)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .liquidGlassSurface(cornerRadius: 20)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                        )
                        .shadow(color: .black.opacity(0.16), radius: 22, y: 8)
                }

                if showSpeakerNotes, let notes = activeSlide?.notes {
                    speakerNotesDrawer(notes)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.top, 14)
            .padding(.horizontal, 28)
            .padding(.bottom, 76)

            controlBar
                .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            let controller = WebDocumentController(environment: webEnvironment)
            slideController = controller
            renderCurrentSlide(using: controller)
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
            webEnvironment.schemeHandler.unregisterDocument(token: "presentation-\(sourceURL.path)")
            slideController?.teardown()
            slideController = nil
        }
        .onChange(of: currentIndex) { _, _ in
            if let slideController {
                renderCurrentSlide(using: slideController)
            }
        }
        .onChange(of: renderOptions) { _, _ in
            slideController?.applyTheme(options: renderOptions, resolvedAppearance: resolvedAppearance)
        }
        .onChange(of: resolvedAppearance) { _, _ in
            slideController?.applyTheme(options: renderOptions, resolvedAppearance: resolvedAppearance)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("presentationStageView")
    }

    private var headerProgressRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Spacer(minLength: 68)
                Text(deck.title ?? sourceURL.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 68)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(12, geo.size.width * progressFraction))
                }
            }
            .frame(height: 3)
        }
        .padding(.horizontal, 4)
    }

    private var controlBar: some View {
        HStack(spacing: 10) {
            Button(action: onPrevious) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(currentIndex <= 0)
            .help("Previous Slide (← / k)")
            .accessibilityIdentifier("presentationPrevButton")

            Text("\(min(currentIndex + 1, max(1, deck.slides.count))) / \(max(1, deck.slides.count))")
                .font(.system(size: 12, weight: .semibold, design: .monospaced).monospacedDigit())
                .frame(minWidth: 54)
                .accessibilityIdentifier("presentationSlideCounter")

            Button(action: onNext) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(currentIndex + 1 >= deck.slides.count)
            .help("Next Slide (→ / Space / j)")
            .accessibilityIdentifier("presentationNextButton")

            if activeSlide?.notes != nil {
                Divider()
                    .frame(height: 14)

                Button(action: onToggleNotes) {
                    Label("Notes", systemImage: "note.text")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(showSpeakerNotes ? Color.accentColor : .primary)
                        .padding(.horizontal, 6)
                        .frame(height: 26)
                }
                .buttonStyle(.plain)
                .help("Toggle Speaker Notes (n)")
                .accessibilityIdentifier("presentationNotesButton")
            }

            Divider()
                .frame(height: 14)

            Button(action: onExit) {
                Label("Exit", systemImage: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 6)
                    .frame(height: 26)
            }
            .buttonStyle(.plain)
            .help("Exit Presentation (Esc)")
            .accessibilityIdentifier("presentationExitButton")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .liquidGlassPill(interactive: true)
    }

    private func speakerNotesDrawer(_ notes: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Speaker Notes")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            ScrollView {
                Text(notes)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .frame(maxWidth: 820)
        .frame(height: 104)
        .liquidGlassSurface(cornerRadius: 14)
    }

    private func renderCurrentSlide(using controller: WebDocumentController) {
        guard let slide = activeSlide else { return }
        let token = "presentation-\(sourceURL.path)"
        webEnvironment.schemeHandler.registerDocument(
            token: token,
            baseDirectory: sourceURL.deletingLastPathComponent()
        )
        let doc = LoadedDocument(
            token: token,
            source: .file(sourceURL),
            content: slide.markdown,
            detectedKind: .markdown
        )
        controller.render(
            document: doc,
            options: renderOptions,
            resolvedAppearance: resolvedAppearance,
            preserveScroll: false,
            presentationMode: true
        )
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard NSApp.keyWindow != nil else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control])
            if !flags.isEmpty { return event }

            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            switch event.keyCode {
            case 53: // Esc
                onExit()
                return nil
            case 124, 121, 49, 125: // Right, PageDown, Space, Down
                onNext()
                return nil
            case 123, 116, 126: // Left, PageUp, Up
                onPrevious()
                return nil
            case 115: // Home
                onGoToSlide(0)
                return nil
            case 119: // End
                onGoToSlide(max(0, deck.slides.count - 1))
                return nil
            default:
                if chars == "j" || chars == "l" {
                    onNext()
                    return nil
                }
                if chars == "k" || chars == "h" {
                    onPrevious()
                    return nil
                }
                if chars == "n" {
                    onToggleNotes()
                    return nil
                }
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}
