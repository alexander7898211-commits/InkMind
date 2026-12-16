import Foundation

struct DayReading: Codable {
    var visited = false
    var seconds = 0.0
    var words = 0
    var pages = 0
    var sessions = 0
    var read: Bool { pages > 0 || seconds >= 60 }
}

struct ReadingBadge: Identifiable {
    let id: String
    let icon: String
    let title: String
    let detail: String
    let value: Int
    let target: Int
}

struct ReadingLife: Codable {
    var days = [String:DayReading]()
    var earned = [String:String]()
    static var calendar: Calendar { Calendar(identifier:.gregorian) }

    static func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format:"%04d-%02d-%02d",c.year ?? 0,c.month ?? 0,c.day ?? 0)
    }
    mutating func visit(_ date: Date) { days[Self.key(date), default:DayReading()].visited = true }
    mutating func add(_ date: Date, seconds: Double = 0, pages: Int = 0, words: Int = 0, session: Bool = false) {
        let key = Self.key(date)
        var day = days[key] ?? DayReading()
        day.visited = true
        day.seconds += max(0,seconds)
        day.pages += max(0,pages)
        day.words += max(0,words)
        if session { day.sessions += 1 }
        days[key] = day
    }
    var total: DayReading {
        days.values.reduce(into:DayReading()) { sum, day in
            sum.words += day.words
            sum.pages += day.pages
            sum.seconds += day.seconds
            sum.sessions += day.sessions
        }
    }
    func streak(_ date: Date) -> Int {
        let cal = Self.calendar
        var d = cal.startOfDay(for: date)
        if days[Self.key(d)]?.read != true { d = cal.date(byAdding:.day,value:-1,to:d) ?? d }
        var length = 0
        while days[Self.key(d)]?.read == true {
            length += 1
            guard let prior = cal.date(byAdding:.day,value:-1,to:d), prior < d else { break }
            d = prior
        }
        return length
    }

    func badges(_ date: Date) -> [ReadingBadge] {
        let chain = streak(date), sum = total
        let stages = [(5,"На одной волне"),(10,"Привычка героя"),(20,"Между строк"),
                      (50,"Хранитель огня"),(100,"Сто вечеров"),(365,"Год в переплёте")]
        var list = stages.map { n, name in
            ReadingBadge(id:"streak\(n)",icon:"flame.fill",title:name,detail:"\(n) дней чтения подряд",value:chain,target:n)
        }
        list += [
            ReadingBadge(id:"p10",icon:"book.pages",title:"Ещё одну страницу",detail:"10 прочитанных страниц",value:sum.pages,target:10),
            ReadingBadge(id:"h1",icon:"hourglass",title:"Потерял счёт времени",detail:"Час за книгами",value:Int(sum.seconds/60),target:60),
            ReadingBadge(id:"w10k",icon:"text.quote",title:"Ловец слов",detail:"10 000 прочитанных слов",value:sum.words,target:10000),
            ReadingBadge(id:"daily50",icon:"wind",title:"Бумажный шторм",detail:"50 страниц за день",value:days.values.map(\.pages).max() ?? 0,target:50),
            ReadingBadge(id:"p500",icon:"books.vertical.fill",title:"Переплётчик",detail:"500 прочитанных страниц",value:sum.pages,target:500),
            ReadingBadge(id:"h24",icon:"moon.stars.fill",title:"Книжные сутки",detail:"24 часа за книгами",value:Int(sum.seconds/3600),target:24),
            ReadingBadge(id:"w1m",icon:"crown.fill",title:"Миллионер",detail:"Миллион прочитанных слов",value:sum.words,target:1000000)
        ]
        return list
    }
    mutating func unlock(_ date: Date) -> [ReadingBadge] {
        let fresh = badges(date).filter { $0.value >= $0.target && earned[$0.id] == nil }
        for item in fresh { earned[item.id] = Self.key(date) }
        return fresh
    }
}

struct PageSample {
    let units: Int
    let pages: Int
    let words: Int
    static func wordCount(_ text: String) -> Int {
        let ns = text as NSString
        var count = 0
        ns.enumerateSubstrings(in:NSRange(location:0,length:ns.length),options:[.byWords,.substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }
}
