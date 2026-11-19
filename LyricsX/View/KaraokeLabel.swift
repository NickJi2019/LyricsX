import Cocoa
import SwiftCF
import LyricsXFoundation
import CoreGraphicsExt
import CoreTextExt

class KaraokeLabel: NSTextField {
    @objc dynamic var isVertical = false {
        didSet {
            clearCache()
            invalidateIntrinsicContentSize()
        }
    }

    @objc dynamic var drawFurigana = false {
        didSet {
            clearCache()
            invalidateIntrinsicContentSize()
        }
    }

    @objc dynamic var useSourceFurigana = true {
        didSet {
            clearCache()
            invalidateIntrinsicContentSize()
        }
    }

    @objc dynamic var drawRomajin = false {
        didSet {
            clearCache()
            invalidateIntrinsicContentSize()
        }
    }

    @objc dynamic var drawKoreanLatin = false {
        didSet {
            guard oldValue != drawKoreanLatin else { return }
            clearCache()
            invalidateIntrinsicContentSize()
        }
    }

    @objc dynamic var drawCyrillicLatin = false {
        didSet {
            guard oldValue != drawCyrillicLatin else { return }
            clearCache()
            invalidateIntrinsicContentSize()
        }
    }

    var isInJapaneseLyrics = false {
        didSet {
            guard isInJapaneseLyrics != oldValue else { return }
            clearCache()
            invalidateIntrinsicContentSize()
        }
    }

    var sourceFurigana: LyricsLine.Attachments.RangeAttribute? {
        didSet {
            clearCache()
            invalidateIntrinsicContentSize()
        }
    }

    override var attributedStringValue: NSAttributedString {
        didSet {
            clearCache()
        }
    }

    override var stringValue: String {
        didSet {
            clearCache()
        }
    }

    @objc override dynamic var font: NSFont? {
        didSet {
            clearCache()
        }
    }

    @objc override dynamic var textColor: NSColor? {
        didSet {
            clearCache()
        }
    }

    private func clearCache() {
        _attrString = nil
        _ctFrame = nil
        needsLayout = true
        needsDisplay = true
        removeProgressAnimation()
    }

    private var _attrString: NSAttributedString?
    private var romajinAnnotations: [(text: String, range: NSRange, isTransliteration: Bool)] = []

    private var attrString: NSAttributedString {
        if let attrString = _attrString {
            return attrString
        }
        let attrString = NSMutableAttributedString(attributedString: attributedStringValue)
        let content = attrString.string
        let string = attrString.string as NSString
        // A short Han-only line is ambiguous even when the system guesses
        // Japanese. Use line kana or the original song's Japanese context.
        let hasJapaneseText = content.containsJapaneseKana || isInJapaneseLyrics
        let isJapaneseLine = hasJapaneseText && string.dominantLanguage == "ja"
        let shouldDrawFurigana = drawFurigana && hasJapaneseText
        let shouldDrawRomajin = drawRomajin && hasJapaneseText
        let otherScriptSpans = shouldDrawRomajin || drawKoreanLatin || drawCyrillicLatin
            ? LyricLatinTransliteration.spans(in: content) : []
        let didApplySourceFurigana = drawFurigana
            && useSourceFurigana
            && sourceFurigana.map { addSourceFurigana($0, to: attrString, content: content) } == true
        let tokenRanges: [NSRange]
        if hasJapaneseText && !isJapaneseLine {
            // A locale alone does not change the whole-line language decision.
            // Scope tokenization to Japanese runs while retaining UTF-16 offsets.
            let pattern = #"[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}\p{M}ー]+"#
            let expression = try? NSRegularExpression(pattern: pattern)
            tokenRanges = expression?.matches(in: content, range: string.fullRange).map(\.range) ?? []
        } else {
            tokenRanges = [string.fullRange]
        }
        let locale = hasJapaneseText ? CFLocale.from(NSLocale(localeIdentifier: "ja")) : nil
        romajinAnnotations = otherScriptSpans.compactMap {
            guard let (text, range) = $0.annotation(
                in: string, korean: drawKoreanLatin, cyrillic: drawCyrillicLatin
            ) else { return nil }
            return (text, range, true)
        }
        for range in tokenRanges {
            let tokenRange = CFRange(location: range.location, length: range.length)
            let tokenizer = CFStringTokenizer.create(string: .from(string), range: tokenRange, locale: locale)
            for tokenType in IteratorSequence(tokenizer) where tokenType.contains(.isCJWordMask) {
                if isVertical {
                    let tokenRange = tokenizer.currentTokenRange()
                    let attr: [NSAttributedString.Key: Any] = [
                        .verticalGlyphForm: true,
                        .baselineOffset: (font?.pointSize ?? 24) * 0.25,
                    ]
                    attrString.addAttributes(attr, range: tokenRange.asNS)
                }
                if shouldDrawFurigana && !didApplySourceFurigana {
                    for (furigana, range) in tokenizer.currentFuriganaAnnotations(in: string) {
                        var attr: [CFAttributedString.Key: Any] = [.ctRubySizeFactor: 0.5]
                        attr[.ctForegroundColor] = textColor
                        let annotation = CTRubyAnnotation.create(furigana, attributes: attr)
                        attrString.addAttribute(.cf(.ctRubyAnnotation), value: annotation, range: range)
                    }
                }
                if shouldDrawRomajin, let (romajin, range) = tokenizer.currentRomanjiAnnotation(in: string),
                   !otherScriptSpans.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) {
                    romajinAnnotations.append((romajin as String, range, false))
                }
            }
        }
        romajinAnnotations.sort { $0.range.location < $1.range.location }
        textColor?.do { attrString.addAttributes([.foregroundColor: $0], range: attrString.fullRange) }
        _attrString = attrString
        return attrString
    }

    private func addSourceFurigana(
        _ sourceFurigana: LyricsLine.Attachments.RangeAttribute,
        to attrString: NSMutableAttributedString,
        content: String
    ) -> Bool {
        var didApply = false
        for attribute in sourceFurigana.attributes {
            guard let range = content.nsRange(fromCharacterRange: attribute.range) else {
                continue
            }
            var attr: [CFAttributedString.Key: Any] = [.ctRubySizeFactor: 0.5]
            attr[.ctForegroundColor] = textColor
            let annotation = CTRubyAnnotation.create(attribute.content as CFString, attributes: attr)
            attrString.addAttribute(.cf(.ctRubyAnnotation), value: annotation, range: range)
            didApply = true
        }
        return didApply
    }

    private var _ctFrame: CTFrame?
//    private var ctFrame: CTFrame {
//        if let ctFrame = _ctFrame {
//            return ctFrame
//        }
//        layoutSubtreeIfNeeded()
//        let progression: CTFrameProgression = isVertical ? .rightToLeft : .topToBottom
//        let frameAttr: [CTFrame.AttributeKey: Any] = [.progression: progression.rawValue as NSNumber]
//        let framesetter = CTFramesetter.create(attributedString: attrString)
//        print(bounds.size)
//        let (suggestSize, fitRange) = framesetter.suggestFrameSize(constraints: bounds.size, frameAttributes: frameAttr)
//        let path = CGPath(rect: CGRect(origin: .zero, size: suggestSize), transform: nil)
//        let ctFrame = framesetter.frame(stringRange: fitRange, path: path, frameAttributes: frameAttr)
//        _ctFrame = ctFrame
//        return ctFrame
//    }

    /// The bounds size `_ctFrame` was laid out for.
    private var ctFrameLayoutSize: CGSize?

    // Keep horizontal transliteration inside the label backing store. This
    // is empty for unannotated rows and the existing Japanese ruby/romaji.
    private var transliterationBottomInset: CGFloat {
        guard !isVertical, romajinAnnotations.contains(where: \.isTransliteration) else { return 0 }
        return ((font?.pointSize ?? 24) * 0.45 + 1).rounded(.up)
    }

    private func ctFrame(_ dirtyRect: NSRect? = nil) -> CTFrame {
        // The layout fits the text into the label's bounds, so it only holds
        // for the size it was made at. A new or reused label draws once at its
        // old, smaller frame before the stack view gives it the size of its
        // new line, and a layout kept from that draw fits none of the text:
        // the line stayed blank until the next line replaced it (#215).
        if let ctFrame = _ctFrame, ctFrameLayoutSize == bounds.size {
            return ctFrame
        }
        if dirtyRect == nil {
            layoutSubtreeIfNeeded()
        }
        let progression: CTFrameProgression = isVertical ? .rightToLeft : .topToBottom
        let frameAttr: [CTFrame.AttributeKey: Any] = [.progression: progression.rawValue as NSNumber]
        let framesetter = CTFramesetter.create(attributedString: attrString)
        // A partial repaint must use the same layout as the progress mask.
        let layoutSize = bounds.size
        let inset = transliterationBottomInset
        let constraints = CGSize(width: layoutSize.width, height: max(0, layoutSize.height - inset))
        let (suggestSize, fitRange) = framesetter.suggestFrameSize(constraints: constraints, frameAttributes: frameAttr)
        let path = CGPath(rect: CGRect(origin: CGPoint(x: 0, y: inset), size: suggestSize), transform: nil)
        let ctFrame = framesetter.frame(stringRange: fitRange, path: path, frameAttributes: frameAttr)
        _ctFrame = ctFrame
        ctFrameLayoutSize = layoutSize
        return ctFrame
    }

    override var intrinsicContentSize: NSSize {
        let progression: CTFrameProgression = isVertical ? .rightToLeft : .topToBottom
        let frameAttr: [CTFrame.AttributeKey: Any] = [.progression: progression.rawValue as NSNumber]
        let framesetter = CTFramesetter.create(attributedString: attrString)
        let constraints = CGSize(width: CGFloat.infinity, height: .infinity)
        var size = framesetter.suggestFrameSize(constraints: constraints, frameAttributes: frameAttr).size
        size.height += transliterationBottomInset
        return size
    }

    override func draw(_ dirtyRect: NSRect) {
//        let image = NSImage(size: dirtyRect.size, flipped: true) { rect in
//            guard let context = NSGraphicsContext.current else { return false }
//            let cgContext = context.cgContext
//            cgContext.textMatrix = .identity
//            cgContext.translateBy(x: 0, y: rect.height)
//            cgContext.scaleBy(x: 1.0, y: -1.0)
//            CTFrameDraw(self.ctFrame, cgContext)
//            return true
//        }
//        image.draw(in: dirtyRect)
        guard let context = NSGraphicsContext.current else { return }
        let cgContext = context.cgContext
        cgContext.textMatrix = .identity
        cgContext.translateBy(x: 0, y: bounds.height)
        cgContext.scaleBy(x: 1.0, y: -1.0)
        CTFrameDraw(ctFrame(dirtyRect), cgContext)

        drawRomajiAnnotations(in: cgContext, frame: ctFrame())
    }

    // MARK: - Progress

    // TODO: multi-line
    private lazy var progressLayer: CALayer = {
        let pLayer = CALayer()
        wantsLayer = true
        layer?.addSublayer(pLayer)
        return pLayer
    }()

    @objc dynamic var progressColor: NSColor? {
        get {
            return progressLayer.backgroundColor.flatMap(NSColor.init)
        }
        set {
            progressLayer.backgroundColor = newValue?.cgColor
        }
    }

    func setProgressAnimation(color: NSColor, progress: [(TimeInterval, Int)]) {
        removeProgressAnimation()
        let textFrame = ctFrame()
        guard let line = textFrame.lines.first,
              let origin = textFrame.lineOrigins(range: CFRange(location: 0, length: 1)).first else {
            return
        }
        var lineBounds = line.bounds()
        let pathOrigin = CTFrameGetPath(textFrame).boundingBoxOfPath.origin
        var transform = CGAffineTransform.translate(x: origin.x + pathOrigin.x, y: origin.y + pathOrigin.y)
        if isVertical {
            transform.transform(by: .swap() * .translate(y: -lineBounds.width))
            transform *= .flip(height: bounds.height)
        } else if pathOrigin.y > 0 {
            // With a reserved strip, the body and annotation must both be
            // converted from Core Text to the overlay's top-down coordinates.
            transform *= .flip(height: bounds.height)
        }
        lineBounds.apply(t: transform)

        if isVertical {
            // Rotated horizontal line metrics do not cover vertical glyph offsets.
            // Keep the full column width while animating only its height.
            lineBounds.origin.x = bounds.minX
            lineBounds.size.width = bounds.width
        }

        let originalLineBounds = lineBounds
        let romajiBounds = drawRomajiAnnotations(in: nil, frame: textFrame)
        if !romajiBounds.isNull {
            // Romaji is drawn separately below the CoreText frame. Include its
            // actual ink in the mask without changing the label's layout size.
            let paddedBounds = CGRect(x: romajiBounds.minX - 1, y: romajiBounds.minY - 1,
                                      width: romajiBounds.width + 2, height: romajiBounds.height + 2)
            lineBounds = lineBounds.union(paddedBounds.applying(.flip(height: bounds.height)))
        }

        progressLayer.anchorPoint = isVertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
        progressLayer.frame = lineBounds
        progressLayer.backgroundColor = color.cgColor
        let mask = CALayer()
        mask.frame = progressLayer.bounds
        let img = NSImage(size: progressLayer.bounds.size, flipped: false) { _ in
            let context = NSGraphicsContext.current!.cgContext
            let ori = lineBounds.applying(.flip(height: self.bounds.height)).origin
            context.concatenate(.translate(x: -ori.x, y: -ori.y))
            CTFrameDraw(textFrame, context)
            self.drawRomajiAnnotations(in: context, frame: textFrame)
            return true
        }
        mask.contents = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
        progressLayer.mask = mask

        guard let index = progress.firstIndex(where: { $0.0 > 0 }) else { return }
        let leadingInset = isVertical ? originalLineBounds.minY - lineBounds.minY : originalLineBounds.minX - lineBounds.minX
        let fullExtent = isVertical ? lineBounds.height : lineBounds.width
        var map = progress.map { time, index -> (TimeInterval, CGFloat) in
            var offset = line.offset(charIndex: index).primary + leadingInset
            if !romajiBounds.isNull {
                if index <= 0 { offset = 0 }
                if index >= stringValue.count { offset = fullExtent }
            }
            return (time, offset)
        }
        if index > 0 {
            let progress = map[index - 1].1 + CGFloat(map[index - 1].0) * (map[index].1 - map[index - 1].1) / CGFloat(map[index].0 - map[index - 1].0)
            map.replaceSubrange(..<index, with: [(0, progress)])
        }

        let duration = map.last!.0
        let animation = CAKeyframeAnimation()
        animation.keyTimes = map.map { ($0.0 / duration) as NSNumber }
        animation.values = map.map { $0.1 }
        animation.keyPath = isVertical ? "bounds.size.height" : "bounds.size.width"
        animation.duration = duration
        progressLayer.add(animation, forKey: "inlineProgress")
    }

    func pauseProgressAnimation() {
        let pausedTime = progressLayer.convertTime(CACurrentMediaTime(), from: nil)
        progressLayer.speed = 0
        progressLayer.timeOffset = pausedTime
    }

    func resumeProgressAnimation() {
        let pausedTime = progressLayer.timeOffset
        progressLayer.speed = 1
        progressLayer.timeOffset = 0
        progressLayer.beginTime = 0
        let timeSincePause = progressLayer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
        progressLayer.beginTime = timeSincePause
    }

    func removeProgressAnimation() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progressLayer.speed = 1
        progressLayer.timeOffset = 0
        progressLayer.removeAnimation(forKey: "inlineProgress")
        progressLayer.frame = .zero
        CATransaction.commit()
    }

    private func positionedRomanization(
        _ string: NSAttributedString, x: CGFloat, floor: CGFloat, fontSize: CGFloat, isTransliteration: Bool
    ) -> (CTLine, CGPoint, CGRect) {
        let line = CTLineCreateWithAttributedString(string)
        let ink = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        let gap = isTransliteration ? max(fontSize * 0.2, ink.maxY + 1) : fontSize * 0.2
        let point = CGPoint(x: x, y: floor - gap)
        return (line, point, ink.applying(.translate(x: point.x, y: point.y)))
    }

    @discardableResult
    private func drawRomajiAnnotations(in context: CGContext?, frame: CTFrame) -> CGRect {
        guard !romajinAnnotations.isEmpty else { return .null }

        var annotationBounds = CGRect.null

        let lines = frame.lines
        // CTFrame's line origins are relative to the path, which starts
        // above the reserved transliteration strip in horizontal layout.
        let pathOrigin = CTFrameGetPath(frame).boundingBoxOfPath.origin
        let origins = frame.lineOrigins(range: CFRangeMake(0, lines.count)).map {
            CGPoint(x: $0.x + pathOrigin.x, y: $0.y + pathOrigin.y)
        }
        var annotationIndex = 0

        // 处理每行和每个 glyph run
        for (line, origin) in zip(lines, origins) {
            var lineDescent: CGFloat = 0
            CTLineGetTypographicBounds(line, nil, &lineDescent, nil)
            let runs = line.glyphRuns
            for run in runs {
                let range = run.stringRange
                var subIndex = 0

                while annotationIndex + subIndex < romajinAnnotations.count {
                    let (romajin, annotationRange, isTransliteration) = romajinAnnotations[annotationIndex + subIndex]
                    if NSRange(location: range.location, length: range.length).contains(annotationRange.location) {
                        var ascent: CGFloat = 0
                        var descent: CGFloat = 0
                        var leading: CGFloat = 0
                        let width = CTRunGetTypographicBounds(run, CFRangeMake(0, 0), &ascent, &descent, &leading)
                        // Query the line's character offset instead of reading
                        // run positions: the latter disturbs cached ruby layout
                        // on subsequent draws of the same CoreText frame.
                        let glyphX = origin.x + line.offset(charIndex: range.location).primary

                        let relativeOffset = CGFloat(annotationRange.location - range.location) / CGFloat(range.length) * width
                        let glyphBounds = CGRect(
                            x: glyphX + relativeOffset,
                            y: origin.y - descent,
                            width: width / CGFloat(range.length) * CGFloat(annotationRange.length),
                            height: ascent + descent
                        )

                        let fontSize = font?.pointSize ?? 24
                        var rubyFontSize = fontSize * (isTransliteration ? 0.4 : 0.3)
                        let rubyFontBase = NSFont.systemFont(ofSize: rubyFontSize)
                        let rubyAttrBase: [NSAttributedString.Key: Any] = [
                            .foregroundColor: textColor ?? .black,
                            .font: rubyFontBase,
                        ]
                        var rubyString = NSAttributedString(string: romajin, attributes: rubyAttrBase)
                        var rubyWidth = rubyString.size().width
                        let maxWidth = glyphBounds.width

                        while rubyWidth > maxWidth * 0.8, rubyFontSize > 1 {
                            rubyFontSize *= 0.9
                            let rubyFont = NSFont.systemFont(ofSize: rubyFontSize)
                            let rubyAttr: [NSAttributedString.Key: Any] = [
                                .font: rubyFont,
                                .foregroundColor: textColor ?? .black,
                            ]
                            rubyString = NSAttributedString(string: romajin, attributes: rubyAttr)
                            rubyWidth = rubyString.size().width
                        }

                        let glyphWidth = glyphBounds.width
                        let xOffset = (glyphWidth - rubyWidth) / 2
                        let (rubyLine, rubyPoint, inkBounds) = positionedRomanization(
                            rubyString, x: glyphBounds.minX + xOffset,
                            floor: isTransliteration ? origin.y - lineDescent : glyphBounds.minY,
                            fontSize: fontSize, isTransliteration: isTransliteration
                        )
                        annotationBounds = annotationBounds.union(inkBounds)
                        if let context = context {
                            context.textPosition = rubyPoint
                            CTLineDraw(rubyLine, context)
                        }

                        subIndex += 1
                    } else {
                        break
                    }
                }
                annotationIndex += subIndex
            }
        }

        // 处理剩余的 annotations
        while annotationIndex < romajinAnnotations.count {
            let (romajin, _, isTransliteration) = romajinAnnotations[annotationIndex]
            if let lastLine = lines.last, let lastOrigin = origins.last, let lastRun = lastLine.glyphRuns.last {
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                let width = CTRunGetTypographicBounds(lastRun, CFRangeMake(0, 0), &ascent, &descent, &leading)
                let glyphX = lastOrigin.x + lastLine.offset(charIndex: lastRun.stringRange.location).primary + width
                let glyphBounds = CGRect(
                    x: glyphX,
                    y: lastOrigin.y - descent,
                    width: width,
                    height: ascent + descent
                )

                let fontSize = font?.pointSize ?? 24
                var rubyFontSize = fontSize * (isTransliteration ? 0.4 : 0.3)
                var rubyAttrBase: [NSAttributedString.Key: Any] = [
                    .foregroundColor: textColor ?? .black,
                ]
                if isTransliteration {
                    rubyAttrBase[.font] = NSFont.systemFont(ofSize: rubyFontSize)
                }
                var rubyString = NSAttributedString(string: romajin, attributes: rubyAttrBase)
                var rubyWidth = rubyString.size().width
                let maxWidth = glyphBounds.width

                while rubyWidth > maxWidth * 0.8, rubyFontSize > 1 {
                    rubyFontSize *= 0.9
                    let rubyFont = NSFont.systemFont(ofSize: rubyFontSize)
                    let rubyAttr: [NSAttributedString.Key: Any] = [
                        .font: rubyFont,
                        .foregroundColor: textColor ?? .black,
                    ]
                    rubyString = NSAttributedString(string: romajin, attributes: rubyAttr)
                    rubyWidth = rubyString.size().width
                }

                let glyphWidth = glyphBounds.width
                let xOffset = (glyphWidth - rubyWidth) / 2
                var lineDescent: CGFloat = 0
                CTLineGetTypographicBounds(lastLine, nil, &lineDescent, nil)
                let (rubyLine, rubyPoint, inkBounds) = positionedRomanization(
                    rubyString, x: glyphBounds.minX + xOffset,
                    floor: isTransliteration ? lastOrigin.y - lineDescent : glyphBounds.minY,
                    fontSize: fontSize, isTransliteration: isTransliteration
                )
                annotationBounds = annotationBounds.union(inkBounds)
                if let context = context {
                    context.textPosition = rubyPoint
                    CTLineDraw(rubyLine, context)
                }
            }
            annotationIndex += 1
        }
        return annotationBounds
    }
}

private extension String {
    func nsRange(fromCharacterRange range: Range<Int>) -> NSRange? {
        guard range.lowerBound >= 0,
              range.upperBound <= count else {
            return nil
        }
        let lowerBound = index(startIndex, offsetBy: range.lowerBound)
        let upperBound = index(startIndex, offsetBy: range.upperBound)
        return NSRange(lowerBound ..< upperBound, in: self)
    }
}
