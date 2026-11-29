import UIKit
import CoreText
import MeetingBookCore

/// The style of a paragraph. It is kept in the text itself, as the first characters of the line, so stored text stays plain text
/// and search, history, packages and sync need no change.
enum TextParagraph: CaseIterable {
    case normal,title,bullet,checklist
    /// A word joiner: it has no width and no glyph, and marks a title line.
    static let titleMark="\u{2060}"
    static let bulletMark="\u{2022} "
    static let openBox="\u{2610} ",checkedBox="\u{2611} "
    /// The characters an exported page may hold beyond a handwriting font's own.
    static let marks: Set<UInt32>=[0x2060,0x2022,0x2610,0x2611]
    var mark: String {
        switch self { case .normal:"";case .title:Self.titleMark;case .bullet:Self.bulletMark;case .checklist:Self.openBox }
    }
    /// The style of a line and the length of its mark in UTF-16 units.
    static func of(_ line: String) -> (style: TextParagraph,mark: Int) {
        let scalars=Array(line.unicodeScalars.prefix(2)).map(\.value)
        if scalars.first == 0x2060 { return (.title,1) }
        if scalars == [0x2022,0x20] { return (.bullet,2) }
        if scalars == [0x2610,0x20] || scalars == [0x2611,0x20] { return (.checklist,2) }
        return (.normal,0)
    }
}

/// Explicit TextKit 1 stack: UIKit retains selection, marked text and native input handling.
@MainActor final class TextBlockView: UITextView, NSTextStorageDelegate, UIGestureRecognizerDelegate {
    nonisolated static let titleKey=NSAttributedString.Key("MeetingBookTitle")
    private let bodyFont: UIFont
    /// A title is written larger and takes two rows of the ruling.
    private var titleFont: UIFont { bodyFont.withSize(bodyFont.pointSize*1.4) }
    override var undoManager: UndoManager? { nil }
    var isInputLocked: () -> Bool = { false }
    private var inputLocked: Bool {isInputLocked()}
    override func insertText(_ text: String) { if !inputLocked {super.insertText(text)} }
    override func deleteBackward() { if !inputLocked {super.deleteBackward()} }
    override func setMarkedText(_ markedText: String?,selectedRange: NSRange) { if !inputLocked {super.setMarkedText(markedText,selectedRange:selectedRange)} }
    override func replace(_ range: UITextRange,withText text: String) { if !inputLocked {super.replace(range,withText:text)} }
    override func paste(_ sender: Any?) { if !inputLocked {super.paste(sender)} }
    override func cut(_ sender: Any?) { if !inputLocked {super.cut(sender)} }
    override func canPerformAction(_ action: Selector,withSender sender: Any?) -> Bool { !inputLocked && super.canPerformAction(action,withSender:sender) }
    let blockID: UUID
    let ruling: StoredRegionLayout
    init(block: TextBlock, content: PageContent, versions: [FontVersion]) {
        blockID=block.id
        ruling=StoredRegionLayout(block:block,template:content.template)
        let storage=NSTextStorage(),manager=NSLayoutManager()
        let container=NSTextContainer(size:CGSize(width:block.frame.width,height:10_000_000))
        container.lineFragmentPadding=0;container.widthTracksTextView=false;container.heightTracksTextView=false
        manager.addTextContainer(container);storage.addLayoutManager(manager);manager.delegate=ruling
        let font=HandwritingFontCatalog.font(catalogID:block.fontCatalogID,personalVersion:versions.first { $0.id == block.fontVersionID },size:block.fontSize ?? content.style.fontSize)
        bodyFont=font
        super.init(frame:CGRect(x:block.frame.x,y:block.frame.y,width:block.frame.width,height:block.frame.height),textContainer:container)
        backgroundColor = .clear;isScrollEnabled=false;textContainerInset = .zero
        let paragraph=NSMutableParagraphStyle();paragraph.lineBreakMode = .byWordWrapping
        storage.delegate=self
        let attributes: [NSAttributedString.Key:Any]=[.font:font,.foregroundColor:Self.ink(block.ink ?? content.style.ink),.paragraphStyle:paragraph]
        attributedText=NSAttributedString(string:block.text,attributes:attributes);typingAttributes=attributes
        // The date over a picture gets the paper behind its letters: no ink reads on every picture, and night paper turns black ink white.
        // Only what lies under the date line counts, so the live page, the leaf and the export agree and notes over a picture look as before.
        let date=block.text.prefix { $0 != "\n" }
        if EditorSession.isDate(date),content.images.contains(where: { $0.zIndex<block.zIndex && $0.frame.x<block.frame.x+block.frame.width && $0.frame.x+$0.frame.width>block.frame.x && $0.frame.y<block.frame.y+ruling.step && $0.frame.y+$0.frame.height>block.frame.y }) {
            let name=PageRenderer.paper(of:content),light=PageRenderer.paperColor(name),dark=PageRenderer.paperColor(name,dark:true)
            storage.addAttribute(.backgroundColor,value:UIColor { @Sendable in $0.userInterfaceStyle == .dark ? dark : light },range:NSRange(location:0,length:String(date).utf16.count))
        }
        accessibilityLabel=String(localized:"Text block")
        let tap=UITapGestureRecognizer(target:self,action:#selector(tapBox(_:)));tap.delegate=self;addGestureRecognizer(tap)
    }
    // Before the text system fixes fonts, so a mark the handwriting font lacks still gets a font that has it.
    nonisolated func textStorage(_ textStorage: NSTextStorage,willProcessEditing editedMask: NSTextStorage.EditActions,range editedRange: NSRange,changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated { styleParagraphs(in:editedRange) }
    }
    private func styleParagraphs(in range: NSRange) {
        let text=textStorage.string as NSString
        var location=text.paragraphRange(for:NSRange(location:min(range.location,text.length),length:0)).location
        while location<text.length {
            let paragraph=text.paragraphRange(for:NSRange(location:location,length:0))
            let title=text.character(at:paragraph.location) == 0x2060
            textStorage.addAttribute(.font,value:title ? titleFont : bodyFont,range:paragraph)
            if title { textStorage.addAttribute(Self.titleKey,value:true,range:paragraph) } else { textStorage.removeAttribute(Self.titleKey,range:paragraph) }
            // Typing carries the paper behind the date on to the next line; it belongs to the date's line only.
            if paragraph.location>0 { textStorage.removeAttribute(.backgroundColor,range:paragraph) }
            location=NSMaxRange(paragraph)
            if location>NSMaxRange(range) { break }
        }
    }
    private func range(_ range: NSRange) -> UITextRange? {
        guard let start=position(from:beginningOfDocument,offset:range.location),let end=position(from:start,offset:range.length) else { return nil }
        return textRange(from:start,to:end)
    }
    /// Gives every paragraph the selection touches this style. The caret keeps its place in the words.
    func setParagraph(_ style: TextParagraph) {
        let selection=selectedRange
        var caret=selection.location,location=NSMaxRange(selection)
        // From the last paragraph to the first, so earlier places stay valid.
        while true {
            let text=self.text as NSString
            let paragraph=text.paragraphRange(for:NSRange(location:min(location,text.length),length:0))
            let old=TextParagraph.of(text.substring(with:paragraph)).mark
            // A title stands on two rows. The first line of a block that has one row only cannot be one; with a line above it, the title moves to the next page instead.
            let fits=style != .title || paragraph.location>0 || ruling.availableLines>=2
            let mark=fits ? style.mark : "",new=(mark as NSString).length
            if let target=range(NSRange(location:paragraph.location,length:old)) { replace(target,withText:mark) }
            if caret>=paragraph.location+old { caret += new-old } else if caret>paragraph.location { caret=paragraph.location+new }
            guard paragraph.location>selection.location,paragraph.location>0 else { break }
            location=paragraph.location-1
        }
        selectedRange=NSRange(location:min(caret,(text as NSString).length),length:0)
        delegate?.textViewDidChange?(self)
    }
    /// Return in a list starts the next item; Return in an empty item ends the list. Answers whether it took the key.
    func continueList(at range: NSRange) -> Bool {
        let text=self.text as NSString
        let paragraph=text.paragraphRange(for:NSRange(location:min(range.location,text.length),length:0))
        let line=text.substring(with:paragraph)
        let (style,mark)=TextParagraph.of(line)
        if style == .title,range.length == 0,range.location<=paragraph.location+mark {
            // Return before the words of a title opens a line above it; the title keeps its mark.
            guard let target=self.range(NSRange(location:paragraph.location,length:0)) else { return false }
            replace(target,withText:"\n");selectedRange=NSRange(location:paragraph.location+1+mark,length:0)
            delegate?.textViewDidChange?(self)
            return true
        }
        guard style == .bullet || style == .checklist,range.location>=paragraph.location+mark else { return false }
        if (line as NSString).substring(from:mark).trimmingCharacters(in:.newlines).isEmpty {
            guard let target=self.range(NSRange(location:paragraph.location,length:mark)) else { return false }
            replace(target,withText:"");selectedRange=NSRange(location:paragraph.location,length:0)
        } else {
            guard let target=self.range(range) else { return false }
            let item="\n"+style.mark
            replace(target,withText:item);selectedRange=NSRange(location:range.location+(item as NSString).length,length:0)
        }
        delegate?.textViewDidChange?(self)
        return true
    }
    /// Backspace behind the dot or box of a list line takes the whole mark away, not only its space. Answers whether it took the key.
    func removeListMark(deleting range: NSRange) -> Bool {
        let text=self.text as NSString
        guard range.length == 1,range.location<text.length else { return false }
        let paragraph=text.paragraphRange(for:NSRange(location:range.location,length:0))
        let (style,mark)=TextParagraph.of(text.substring(with:paragraph))
        guard style == .bullet || style == .checklist,NSMaxRange(range) == paragraph.location+mark,let target=self.range(NSRange(location:paragraph.location,length:mark)) else { return false }
        replace(target,withText:"");selectedRange=NSRange(location:paragraph.location,length:0)
        delegate?.textViewDidChange?(self)
        return true
    }
    /// The mark of a title has no width. The caret belongs behind it, or typing would push the mark off the start of its line.
    func keepCaretBehindTitleMark() {
        let text=self.text as NSString,caret=selectedRange
        guard caret.length == 0,caret.location<text.length,text.character(at:caret.location) == 0x2060,
              text.paragraphRange(for:NSRange(location:caret.location,length:0)).location == caret.location else { return }
        selectedRange=NSRange(location:caret.location+1,length:0)
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    /// A tap on the box of a checklist line ticks it or clears it.
    @objc private func tapBox(_ gesture: UITapGestureRecognizer) {
        guard isEditable,!inputLocked,layoutManager.numberOfGlyphs>0 else { return }
        let point=gesture.location(in:self),text=self.text as NSString
        let index=layoutManager.characterIndex(for:point,in:textContainer,fractionOfDistanceBetweenInsertionPoints:nil)
        guard index<text.length,[0x2610,0x2611].contains(text.character(at:index)),text.paragraphRange(for:NSRange(location:index,length:0)).location == index else { return }
        let box=layoutManager.boundingRect(forGlyphRange:layoutManager.glyphRange(forCharacterRange:NSRange(location:index,length:1),actualCharacterRange:nil),in:textContainer)
        guard box.insetBy(dx:-10,dy:-6).contains(point),let target=range(NSRange(location:index,length:1)) else { return }
        let caret=selectedRange
        replace(target,withText:text.character(at:index) == 0x2610 ? "\u{2611}" : "\u{2610}")
        selectedRange=caret
        delegate?.textViewDidChange?(self)
    }
    required init?(coder: NSCoder) { nil }
    // A block reaches down to the end of its region, but only the lines it has written on are its own. A tap on a free line further down reaches the paper and starts a new block there.
    /// How far down the written text reaches inside this block.
    var usedHeight: CGFloat { layoutManager.ensureLayout(for:textContainer);return layoutManager.usedRect(for:textContainer).maxY }
    var ownedHeight: CGFloat { min(bounds.height,usedHeight+ruling.step) }
    override func point(inside point: CGPoint,with event: UIEvent?) -> Bool { super.point(inside:point,with:event) && point.y<=ownedHeight }
    // The frame VoiceOver and automation see covers the owned lines and not the free ones below.
    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(CGRect(x:0,y:0,width:bounds.width,height:ownedHeight),in:self) }
        set { super.accessibilityFrame=newValue }
    }
    // UIKit activates a text view at the start of its text, here exactly on the top edge. Rounded to a pixel that point can fall onto the paper above, and the paper answers with a new block.
    override var accessibilityActivationPoint: CGPoint {
        get { let frame=accessibilityFrame;return CGPoint(x:frame.midX,y:frame.midY) }
        set { super.accessibilityActivationPoint=newValue }
    }
    override func caretRect(for position: UITextPosition) -> CGRect {
        var caret=super.caretRect(for:position)
        layoutManager.ensureLayout(for:textContainer)
        let offset=offset(from:beginningOfDocument,to:position),length=(text as NSString).length
        let baseline: Double
        if offset == length && (length == 0 || text.hasSuffix("\n") || text.hasSuffix("\r")) {
            let used=canonicalBaselines()
            // A title takes two rows, so the next free row follows the last used baseline, not the count of lines.
            baseline=(used.last.flatMap { last in ruling.baselines.first { $0>last+0.5 } } ?? ruling.baseline(at:used.count))-frame.minY
        } else if layoutManager.numberOfGlyphs>0 {
            let glyph=layoutManager.glyphIndexForCharacter(at:min(offset,max(0,length-1)))
            baseline=layoutManager.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil).minY+layoutManager.location(forGlyphAt:glyph).y
        } else { return caret }
        let font=font ?? .systemFont(ofSize:30)
        caret.origin.y=baseline-font.ascender;caret.size.height=font.ascender-font.descender
        return caret
    }
    // Light as stored, dark as PencilKit shows it on a dark canvas; one instance per name, and black stays grey-space so a PDF prints it pure black.
    private static let inks: [String:UIColor]=["graphite":[41,42,43,214,212,212],"marine":[61,85,122,133,157,194],
                                              "plum":[117,59,103,196,138,182],"ochre":[174,112,69,186,124,81],"teal":[65,123,122,132,190,189]].mapValues { (v: [CGFloat]) in
        let light=UIColor(red:v[0]/255,green:v[1]/255,blue:v[2]/255,alpha:1),dark=UIColor(red:v[3]/255,green:v[4]/255,blue:v[5]/255,alpha:1)
        return UIColor { @Sendable in $0.userInterfaceStyle == .dark ? dark : light }
    }.merging(["black":UIColor { @Sendable in $0.userInterfaceStyle == .dark ? .white : .black }]) { a,_ in a }
    static func ink(_ name: String) -> UIColor {
        switch name {
        case "blue":.systemBlue;case "red":.systemRed;case "green":.systemGreen;case "purple":.systemPurple;default:inks[name] ?? inks["black"]!
        }
    }
    func canonicalBaselines() -> [Double] {
        layoutManager.ensureLayout(for:textContainer)
        var result: [Double]=[]
        layoutManager.enumerateLineFragments(forGlyphRange:layoutManager.glyphRange(for:textContainer)) { _,_,_,range,_ in
            guard range.length>0 else { return }
            let rect=self.layoutManager.lineFragmentRect(forGlyphAt:range.location,effectiveRange:nil)
            let location=self.layoutManager.location(forGlyphAt:range.location)
            result.append(Double(self.frame.minY+rect.minY+location.y))
        }
        return result
    }
    func validateInkEnvelope() throws {
        layoutManager.ensureLayout(for:textContainer)
        var previousDescent=0.0,previousBaseline=frame.minY,failure=false,lineIndex=0
        layoutManager.enumerateLineFragments(forGlyphRange:layoutManager.glyphRange(for:textContainer)) { rect,_,_,range,stop in
            guard lineIndex<self.ruling.availableLines else { stop.pointee=true;return };lineIndex += 1
            let characters=self.layoutManager.characterRange(forGlyphRange:range,actualGlyphRange:nil)
            let line=CTLineCreateWithAttributedString(self.textStorage.attributedSubstring(from:characters))
            let bounds=CTLineGetBoundsWithOptions(line,.useGlyphPathBounds)
            let baseline=Double(self.frame.minY+rect.minY+self.layoutManager.location(forGlyphAt:range.location).y)
            if bounds.height.isFinite && !bounds.isNull {
                if baseline-max(0,bounds.maxY)<previousBaseline+previousDescent-0.5 { failure=true }
                previousDescent=max(0,-bounds.minY)
            }
            previousBaseline=baseline
        }
        if failure { throw EditorLayoutError.inkDoesNotFit }
    }
    func validateVisibleContent() throws {
        try validateInkEnvelope()
        let visibleGlyphs=layoutManager.glyphRange(for:textContainer)
        let visibleCharacters=layoutManager.characterRange(forGlyphRange:visibleGlyphs,actualGlyphRange:nil)
        guard NSMaxRange(visibleCharacters)==textStorage.length,(canonicalBaselines().last ?? -.infinity)<=(ruling.baselines.last ?? -.infinity)+0.5 else { throw NotebookError.invalidModel }
    }
    static func paginate(block: TextBlock, content: PageContent, versions: [FontVersion]) throws -> [TextBlock] {
        var remaining=block.text,chunks: [TextBlock]=[]
        repeat {
            var candidate=block;candidate.text=remaining
            if !chunks.isEmpty,let region=content.template.writingRegions.first(where: { $0.id == block.writingRegionID }) {
                candidate.frame=region.frame;candidate.baselineIndex=0
            }
            let view=TextBlockView(block:candidate,content:content,versions:versions)
            let manager=view.layoutManager;manager.ensureLayout(for:view.textContainer)
            try view.validateInkEnvelope()
            // Rows, not lines: a title line takes two rows of the ruling.
            var end=0,full=false
            let lastRow=view.ruling.baselines.last ?? -.infinity
            manager.enumerateLineFragments(forGlyphRange:manager.glyphRange(for:view.textContainer)) { rect,_,_,range,stop in
                let baseline=Double(view.frame.minY+rect.maxY)
                if baseline>lastRow+0.5 { full=true;stop.pointee=true;return }
                end=NSMaxRange(manager.characterRange(forGlyphRange:range,actualGlyphRange:nil));full=baseline >= lastRow-0.5
            }
            if remaining.isEmpty { chunks.append(candidate);break }
            let source=remaining as NSString
            end=min(end,source.length)
            if end<source.length, end>0 {
                let sequence=source.rangeOfComposedCharacterSequence(at:end)
                if sequence.location<end { end=sequence.location }
            }
            guard end>0 else { throw NotebookError.invalidModel }
            candidate.text=source.substring(to:end)
            if !chunks.isEmpty { candidate=Self.copy(candidate,id:UUID()) }
            chunks.append(candidate);remaining=source.substring(from:end)
            if remaining.isEmpty,full,(candidate.text.hasSuffix("\n") || candidate.text.hasSuffix("\r")) {
                var empty=Self.copy(candidate,id:UUID());empty.text=""
                if let region=content.template.writingRegions.first(where: { $0.id == block.writingRegionID }) { empty.frame=region.frame;empty.baselineIndex=0 }
                chunks.append(empty)
            }
            guard chunks.count<=5000 else { throw NotebookError.invalidModel }
        } while !remaining.isEmpty
        return chunks
    }
    static func copy(_ block: TextBlock, id: UUID) -> TextBlock {
        var copy=TextBlock(id:id,text:block.text,frame:block.frame,zIndex:block.zIndex,fontVersionID:block.fontVersionID)
        copy.fontSize=block.fontSize;copy.ink=block.ink;copy.fontCatalogID=block.fontCatalogID
        copy.writingRegionID=block.writingRegionID;copy.baselineIndex=block.baselineIndex
        return copy
    }
}

final class StoredRegionLayout: NSObject, NSLayoutManagerDelegate {
    let baselines: [Double]
    let originY: Double
    let step: Double
    var availableLines: Int { baselines.count }
    init(block: TextBlock, template: TemplateInstance) {
        originY=block.frame.y
        let exact=template.writingRegions.first { $0.frame == block.frame }
        let region=template.writingRegions.first { $0.id == block.writingRegionID } ?? exact
            ?? template.writingRegions.first { $0.frame.x<block.frame.x+block.frame.width && $0.frame.x+$0.frame.width>block.frame.x && $0.frame.y<block.frame.y+block.frame.height && $0.frame.y+$0.frame.height>block.frame.y }
        step=region?.baselineStep ?? template.geometry.ruling
        let minimum=block.writingRegionID == nil && exact == nil ? block.frame.y+step : block.frame.y
        baselines=region.map { Array($0.baselines.dropFirst(block.baselineIndex ?? 0)).filter { $0>=minimum && $0<=block.frame.y+block.frame.height } } ?? []
    }
    func baseline(at index: Int) -> Double {
        if baselines.indices.contains(index) { return baselines[index] }
        return (baselines.last ?? originY)+Double(index-baselines.count+1)*step
    }
    func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor textContainer: NSTextContainer?, atEnd layoutFinishedFlag: Bool) {
        guard let container=textContainer,layoutManager.extraLineFragmentTextContainer === container else { return }
        let original=layoutManager.extraLineFragmentRect
        let start=original.minY
        let target=baselines.first { $0>start+originY+0.5 } ?? (baselines.last ?? originY)+step
        let rect=CGRect(x:original.minX,y:start,width:original.width,height:max(1,target-originY-start))
        layoutManager.setExtraLineFragmentRect(rect,usedRect:CGRect(x:rect.minX,y:rect.minY,width:0,height:rect.height),textContainer:container)
    }
    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<CGRect>, lineFragmentUsedRect used: UnsafeMutablePointer<CGRect>, baselineOffset: UnsafeMutablePointer<CGFloat>, in container: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        let y=Double(rect.pointee.minY)+originY
        var target=baselines.first { $0>y+0.5 } ?? ((baselines.last ?? originY)+max(1,ceil((y-(baselines.last ?? originY)+0.5)/step))*step)
        // A title is written larger and stands on the second row.
        let character=layoutManager.characterIndexForGlyph(at:glyphRange.location)
        if let storage=layoutManager.textStorage,character<storage.length,storage.attribute(TextBlockView.titleKey,at:character,effectiveRange:nil) != nil {
            target=baselines.first { $0>target+0.5 } ?? target+step
        }
        let height=max(1,target-y)
        rect.pointee.size.height=height;used.pointee.size.height=height;baselineOffset.pointee=height
        return true
    }
}

enum EditorLayoutError: LocalizedError {
    case inkDoesNotFit
    var errorDescription: String? { String(localized:"The text is too tall for this ruling. Choose a smaller size; your draft was kept.") }
}
