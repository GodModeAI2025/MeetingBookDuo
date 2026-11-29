import Foundation

/// The parts of a hit that "Search term in" names.
enum SourceField: String, CaseIterable, Sendable {
    case title,content,context
    var title: LocalizedStringResource { switch self { case .title:"Name";case .content:"Content";case .context:"Belonging" } }
}

/// BM25F over name (weight 3), belonging (1.5) and content (1) with k1 1.2 and b 0.75 per field, analysed for German.
/// N, df and the average field lengths come from the hits being ranked, every source together, so scores compare across sources.
enum SourceRanking {
    static let k1=1.2,b=0.75,fieldWeights=[3.0,1.5,1.0]
    // shortcut: a field counts with its first 20 000 bytes, content over all its parts; raise it when long notes rank too low.
    static let maximumBytes=20_000

    /// Best first; equal scores keep the order the sources gave. A word counts only in the fields it was searched in.
    static func ranked(_ hits: [SourceHit],text: String,fields: Set<SourceField>) -> [SourceHit] {
        let scores=scores(hits.map(\.parts),text:text,fields:fields)
        return hits.indices.sorted { scores[$0] != scores[$1] ? scores[$0]>scores[$1] : $0<$1 }.map { hits[$0] }
    }
    static func idf(documentFrequency df: Int,count n: Int) -> Double { log((Double(n-df)+0.5)/(Double(df)+0.5)+1) }
    /// Query words as the ranker compares them: folded, stemmed, without stop words, each once.
    static func terms(_ text: String) -> [String] { analysed(text,fields:[]).map { String(decoding:$0.bytes,as:UTF8.self) } }

    /// A query word with its letter count and the fields it was searched in: title, context, content.
    private struct Term { let bytes: [UInt8],letters: Int;var fields: [Bool] }
    private typealias Folding = (entry: UInt64,alone: Bool)

    static func scores(_ documents: [(title: String,context: String,content: [String])],text: String,fields: Set<SourceField>) -> [Double] {
        let terms=analysed(text,fields:fields),n=documents.count,t=terms.count
        guard t>0 else { return Array(repeating:0,count:n) }
        let used=(0..<3).map { field in terms.contains { $0.fields[field] } }
        // Per hit and field (title, context, content): token count, and each term's summed match weight.
        var lengths=[Double](repeating:0,count:n*3),frequencies=[Double](repeating:0,count:n*3*t)
        var folded=[UInt8](repeating:0,count:maximumBytes*4+2),cache: [UInt32:Folding]=[:]
        for (index,document) in documents.enumerated() {
            for (field,texts) in [[document.title],[document.context],document.content].enumerated() where used[field] {
                let slot=index*3+field
                var budget=maximumBytes
                for text in texts where budget>0 {
                    let (bytes,tokens,read)=fold(text,into:&folded,limit:budget,cache:&cache)
                    budget -= read
                    lengths[slot] += Double(tokens)
                    folded.withUnsafeBufferPointer { buffer in
                        for term in 0..<t where terms[term].fields[field] { frequencies[slot*t+term] += frequency(of:terms[term],in:buffer.baseAddress!,count:bytes) }
                    }
                }
            }
        }
        // As in Lucene, a field's average length counts only the hits that have the field.
        let averages=(0..<3).map { field in
            let present=(0..<n).map { lengths[$0*3+field] }.filter { $0>0 }
            return present.isEmpty ? 0 : present.reduce(0,+)/Double(present.count)
        }
        let idfs=(0..<t).map { term in idf(documentFrequency:(0..<n).filter { index in (0..<3).contains { frequencies[(index*3+$0)*t+term]>0 } }.count,count:n) }
        return (0..<n).map { index in
            (0..<t).reduce(0) { score,term in
                var frequency=0.0
                for field in 0..<3 {
                    let slot=index*3+field,value=frequencies[slot*t+term]
                    if value>0 { frequency += fieldWeights[field]*value/(1-b+b*lengths[slot]/averages[field]) }
                }
                return score+idfs[term]*frequency*(k1+1)/(k1+frequency)
            }
        }
    }

    private static func analysed(_ text: String,fields chosen: Set<SourceField>) -> [Term] {
        var terms: [Term]=[],folded: [UInt8]=[],cache: [UInt32:Folding]=[:]
        let fields=[SourceField.title,.context,.content].map(chosen.contains)
        let count=fold(text,into:&folded,limit:maximumBytes,cache:&cache).bytes
        for token in folded[..<count].split(separator:0x20) {
            let bytes=Array(token.prefix(token.withUnsafeBufferPointer { stemLength($0.baseAddress!,$0.count) }))
            if !terms.contains(where: { $0.bytes == bytes }) { terms.append(Term(bytes:bytes,letters:bytes.filter { $0 & 0xC0 != 0x80 }.count,fields:fields)) }
        }
        return terms
    }

    /// Sum over the tokens holding the term: 1 for the word itself, and for terms of four letters or more 0.6 in a compound
    /// that starts or ends with it (heizungsanlage, zusatzbudgets), 0.3 for its letters anywhere else (kalenderabgleich, planet).
    private static func frequency(of term: Term,in folded: UnsafePointer<UInt8>,count: Int) -> Double {
        term.bytes.withUnsafeBufferPointer { bytes in
            let length=bytes.count,word=bytes.baseAddress!,first=word[0]
            var total=0.0,position=1
            while position+length <= count {
                guard folded[position] == first,same(folded+position,word,length) else { position += 1;continue }
                var start=position,end=position+length
                while folded[start-1] != 0x20 { start -= 1 }
                while end<count && folded[end] != 0x20 { end += 1 }
                let left=position-start,right=end-position-length
                // Ending where the stemmer would cut counts like ending with the token: "zusatzbudgets" ends with "budget".
                let atStemEnd=start+stemLength(folded+start,end-start) == position+length
                if left == 0 && (right == 0 || atStemEnd) { total += 1 }
                else if term.letters >= 4 { total += (left == 0 && right >= 3) || (left >= 2 && (right == 0 || atStemEnd)) ? 0.6 : 0.3 }
                position=end
            }
            return total
        }
    }
    private static func same(_ a: UnsafePointer<UInt8>,_ b: UnsafePointer<UInt8>,_ count: Int) -> Bool {
        var index=0
        while index<count { if a[index] != b[index] { return false };index += 1 }
        return true
    }

    /// Strips one of -ern, -en, -er, -es, -e, -n, -s when four bytes stay: rechnungen → rechnung, tagen → tage.
    /// The s of -is, -us and -ss belongs to the stem (preis, status, prozess); -nisse keeps one s (ergebnisse → ergebnis).
    private static func stemLength(_ token: UnsafePointer<UInt8>,_ count: Int) -> Int {
        guard count >= 5 else { return count }
        let last=token[count-1],second=token[count-2],third=token[count-3]
        var stem=count
        if count >= 7 && third == 0x65 && second == 0x72 && last == 0x6E { stem=count-3 }
        else if count >= 6 && second == 0x65 && (last == 0x6E || last == 0x72 || last == 0x73) { stem=count-2 }
        else if last == 0x73 && (second == 0x69 || second == 0x75 || second == 0x73) { return count }
        else if last == 0x65 || last == 0x6E || last == 0x73 { stem=count-1 }
        if stem >= 5 && token[stem-4] == 0x6E && token[stem-3] == 0x69 && token[stem-2] == 0x73 && token[stem-1] == 0x73 { stem -= 1 }
        return stem
    }

    private static let stopWords=Set("der die das den dem des ein eine einer einem einen eines und oder mit im in am an zu zum zur fur von vom auf aus bei ist als".split(separator:" ").map { word in
        word.utf8.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    })
    private static func isStopWord(_ token: UnsafePointer<UInt8>,_ count: Int) -> Bool {
        guard count <= 5 else { return false }
        var key: UInt64=0,index=0
        while index<count { key=key &<< 8 | UInt64(token[index]);index += 1 }
        return stopWords.contains(key)
    }

    /// Writes the tokens of the first `limit` bytes of `text` into `buffer`, each after a space and folded: lowercase,
    /// NFKD without marks, ß as ss, stop words left out. Returns the bytes written, the tokens and the bytes read.
    private static func fold(_ text: String,into buffer: inout [UInt8],limit: Int,cache: inout [UInt32:Folding]) -> (bytes: Int,tokens: Int,read: Int) {
        var text=text
        return text.withUTF8 { input in
            var read=min(input.count,limit)
            while read>0 && read<input.count && input[read] & 0xC0 == 0x80 { read -= 1 }
            // A scalar folds to at most 8 bytes, a 2-byte one so to 4 per input byte; plus the leading and a closing space.
            if buffer.count<read*4+2 { buffer=Array(repeating:0,count:read*4+2) }
            let (bytes,tokens)=buffer.withUnsafeMutableBufferPointer { output in
                latin.withUnsafeBufferPointer { fold(UnsafeBufferPointer(rebasing:input[..<read]),into:output.baseAddress!,table:$0.baseAddress!,cache:&cache) }
            }
            return (bytes,tokens,read)
        }
    }
    private static func fold(_ input: UnsafeBufferPointer<UInt8>,into target: UnsafeMutablePointer<UInt8>,table: UnsafePointer<UInt64>,cache: inout [UInt32:Folding]) -> (bytes: Int,tokens: Int) {
        target[0]=0x20
        var read=0,write=1,start=1,tokens=0
        let total=input.count
        guard total>0,let source=input.baseAddress else { return (write,tokens) }
        // No helper closures here: a captured counter costs an exclusivity check per byte in debug builds.
        while read <= total {
            var entry: UInt64,alone=false
            let lead=read<total ? source[read] : 0x20
            if lead<0x80 { entry=table[Int(lead)];read += 1 }
            else {
                let length=lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : 2
                var scalar=UInt32(lead) & (0x7F &>> UInt32(length)),offset=1
                while offset<length { scalar=scalar &<< 6 | UInt32(source[read+offset] & 0x3F);offset += 1 }
                read += length
                if scalar<0x370 { entry=table[Int(scalar)] }
                else if let known=cache[scalar] { entry=known.entry;alone=known.alone }
                else { let folding=folding(Unicode.Scalar(scalar)!);cache[scalar]=folding;entry=folding.entry;alone=folding.alone }
            }
            if entry == UInt64.max { if write>start { close(target,&write,&start,&tokens) };continue }
            if alone && write>start { close(target,&write,&start,&tokens) }
            while entry != 0 { target[write]=UInt8(entry & 0xFF);write += 1;entry=entry &>> 8 }
            if alone { close(target,&write,&start,&tokens) }
        }
        return (write,tokens)
    }
    /// Ends the token being written: a stop word is taken back, any other gets its closing space and counts.
    private static func close(_ target: UnsafeMutablePointer<UInt8>,_ write: inout Int,_ start: inout Int,_ tokens: inout Int) {
        guard write>start else { return }
        if write-start <= 5 && isStopWord(target+start,write-start) { write=start;return }
        target[write]=0x20;write += 1;start=write;tokens += 1
    }

    /// Folded bytes of every scalar below U+0370, packed from the low byte up.
    private static let latin=(0..<0x370).map { folding(Unicode.Scalar(UInt32($0))!).entry }
    /// .max ends a token, 0 drops a combining mark. Ideographs, kana and Hangul syllables are one token each:
    /// those scripts put no spaces between words.
    private static func folding(_ scalar: Unicode.Scalar) -> Folding {
        let properties=scalar.properties,value=scalar.value
        if properties.generalCategory == .nonspacingMark { return (0,false) }
        guard properties.isAlphabetic || properties.numericType != nil else { return (.max,false) }
        let decomposed=String(scalar).decomposedStringWithCompatibilityMapping.lowercased().replacingOccurrences(of:"ß",with:"ss")
        var bytes=Array(String(String.UnicodeScalarView(decomposed.unicodeScalars.filter { $0.properties.generalCategory != .nonspacingMark })).utf8)
        // Longer foldings keep the character as it is: a Hangul syllable would become three jamo.
        if bytes.count>8 { bytes=Array(String(scalar).utf8) }
        let alone=properties.isIdeographic || [0x3040...0x30FF,0x31F0...0x31FF,0xAC00...0xD7A3,0xFF66...0xFF9D].contains { $0.contains(value) }
        return (bytes.reversed().reduce(0) { $0 << 8 | UInt64($1) },alone)
    }
}
