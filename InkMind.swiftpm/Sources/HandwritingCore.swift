import Foundation

struct PenCorrection:Identifiable,Codable,Equatable {
    var id=UUID()
    var from:String
    var to:String

    // Propose the smallest changed group of words. Never silently store a
    // sentence just because a user edited the recognition result.
    static func change(_ old:String,_ new:String)->Self? {
        let a=old.split(whereSeparator:\.isWhitespace),b=new.split(whereSeparator:\.isWhitespace)
        var i=0,x=a.count,y=b.count
        while i<min(x,y),a[i]==b[i] {i+=1}
        while x>i,y>i,a[x-1]==b[y-1] {x-=1;y-=1}
        guard i<x,i<y else{return nil}
        var left=String(a[i..<x].joined(separator:" ")),right=String(b[i..<y].joined(separator:" "))
        while let c=left.last,c==right.last,c.isPunctuation {left.removeLast();right.removeLast()}
        while let c=left.first,c==right.first,c.isPunctuation {left.removeFirst();right.removeFirst()}
        guard !left.isEmpty,!right.isEmpty,left != right,left.count<=64,right.count<=64 else{return nil}
        return Self(from:left,to:right)
    }
}

struct PenDictionary {
    private let rules:[String:String]
    private let pattern:NSRegularExpression?
    init(_ entries:[PenCorrection]) {
        var table=[String:String]()
        for item in entries where !item.from.isEmpty && !item.to.isEmpty {
            table[item.from.lowercased()]=item.to
        }
        rules=table
        let paths=table.keys.sorted{$0.count>$1.count}.map{NSRegularExpression.escapedPattern(for:$0)}
        let boundary=#"[\p{L}\p{M}\p{N}_-]"#
        pattern=paths.isEmpty ? nil : try? NSRegularExpression(
            pattern:"(?<!"+boundary+")(?:"+paths.joined(separator:"|")+")(?!"+boundary+")",
            options:.caseInsensitive)
    }
    func apply(_ value:String)->String {
        guard let pattern else{return value}
        let input=value as NSString
        let out=NSMutableString(string:value)
        for hit in pattern.matches(in:value,range:NSRange(location:0,length:input.length)).reversed(){
            let word=input.substring(with:hit.range)
            guard var replacement=rules[word.lowercased()] else{continue}
            if word.count>1,word.uppercased()==word,word.lowercased() != word {
                replacement=replacement.uppercased()
            }else if word.first?.isUppercase==true,let first=replacement.first {
                replacement=first.uppercased()+replacement.dropFirst()
            }
            out.replaceCharacters(in:hit.range,with:replacement)
        }
        return out as String
    }
}

struct PenContext {
    var preceding:String=""
    var nearby:String=""
    var useLines=true
    var prefix:String {
        guard useLines else{return ""}
        let clean=preceding.trimmingCharacters(in:.whitespacesAndNewlines)
        return clean.isEmpty ? "":String((clean+" ").suffix(20))
    }
    // A word boundary supplies no vocabulary, but keeps ML Kit's native string non-null.
    static func sdkPrefix(_ value:String)->String {
        let cleaned=value.replacingOccurrences(of:"\u{0}",with:" ")
        return cleaned.isEmpty ? " ":String(cleaned.suffix(20))
    }
    func continuing(_ previous:String,with line:String)->String {
        useLines ? String((previous+line+" ").suffix(20)):""
    }
    var suggestedLanguage:String {
        let sample=String(preceding.suffix(160))+" "+String(nearby.prefix(160))
        let cyrillic=sample.unicodeScalars.filter{(0x400...0x4FF).contains($0.value)}.count
        let latin=sample.unicodeScalars.filter{$0.isASCII && CharacterSet.letters.contains($0)}.count
        return latin>cyrillic ? "en":"ru"
    }
    static func words(_ value:String)->Set<String>{
        Set(value.lowercased().split{!$0.isLetter}.filter{$0.count>=3}.map(String.init))
    }
    // Only re-rank hypotheses the handwriting engine actually returned.
    func ranked(_ candidates:[String],dictionary:PenDictionary)->[String] {
        let vocabulary=Self.words(String(nearby.prefix(2500))+" "+String(preceding.suffix(500)))
        var best="",top=Int.min,options=[String]()
        for (index,raw) in candidates.enumerated() {
            let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !value.isEmpty else{continue}
            let fixed=dictionary.apply(value)
            let score=3*min(3,Self.words(fixed).intersection(vocabulary).count)-index
            if score>top {top=score;best=fixed}
            for item in [fixed,value] where !options.contains(item) {options.append(item)}
        }
        return best.isEmpty ? []:[best]+options.filter{$0 != best}
    }
}

// Bounds are in PencilKit canvas units. Group the tall strokes first so
// isolated dots, accents and crossbars attach to the closest line.
enum PenLines {
    static func groups(_ boxes:[CGRect])->[[Int]] {
        guard !boxes.isEmpty else{return []}
        let heights=boxes.map(\.height).filter{$0>3}.sorted()
        let typical=heights.isEmpty ? CGFloat(16):heights[heights.count/2]
        let split=max(3,typical*0.34)
        var rows=[[Int]](),centers=[CGFloat]()
        let byY=boxes.indices.sorted{boxes[$0].midY<boxes[$1].midY}
        for i in byY where boxes[i].height>=split {
            let middle=boxes[i].midY
            if let y=centers.last, middle-y<typical*0.77 {
                let j=centers.count-1
                rows[j].append(i);centers[j]+=(middle-y)/CGFloat(rows[j].count)
            }else{rows.append([i]);centers.append(middle)}
        }
        if rows.isEmpty {return [Array(boxes.indices)]}
        for i in byY where boxes[i].height<split {
            let y=boxes[i].midY
            let k=centers.indices.min{abs(centers[$0]-y)<abs(centers[$1]-y)} ?? 0
            rows[k].append(i)
        }
        return rows.map{$0.sorted()}
    }
}

enum PenTranscripts {
    static func combine(_ lines:[[String]])->[String]{
        let first=lines.compactMap(\.first)
        guard !first.isEmpty,first.count==lines.count else{return []}
        var choices=[first.joined(separator:"\n")]
        for offset in 1...4 {
            for i in lines.indices where lines[i].indices.contains(offset) {
                var copy=first
                copy[i]=lines[i][offset]
                choices.append(copy.joined(separator:"\n"))
                if choices.count==7 {return choices}
            }
        }
        return choices
    }
}
