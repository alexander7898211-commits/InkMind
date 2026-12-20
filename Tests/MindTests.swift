import Foundation

@main enum MindTests {
    static func verify(_ ok: Bool, line: Int = #line) {
        if !ok { FileHandle.standardError.write(Data("MindTests.swift:\(line): error: assertion failed\n".utf8)); exit(1) }
    }
    static func main() throws {
        let a = MindNote(title:"Город",text:"[[Маяк]] [[Маяк]] @Алиса #поездки ![[Список]] [[План]]")
        let b = MindNote(title:"Маяк",text:"Берег",pin:SIMD3<Float>(0.12,0.22,0.61))
        let c = MindNote(title:"Алиса",kind:"Человек")
        let d = MindNote(title:"Список",links:[MindArc(target:b.id,label:"Источник")])
        let e = MindNote(title:"План",deleted:true)
        let f = MindNote(title:"Закупки",parent:d.id)
        var s = MindSpace(notes:[a,b,c,d,e,f])
        let oldData = try JSONEncoder().encode(s)
        var old = try JSONDecoder().decode(MindSpace.self,from:oldData)
        verify(old.directories.isEmpty && old.layout.dark && old.layout.background == MindLayout.graphite)
        old.layout.backgroundRGB = -5
        verify(old.layout.background == MindLayout.graphite)
        old.layout.backgroundRGB = 0xFEFEFE
        verify(!old.layout.dark)
        let trip = MindDirectory(name:"Путешествие")
        let sea = MindDirectory(name:"Море",parent:trip.id)
        verify(old.setFolder(trip))
        verify(old.setFolder(sea))
        verify(!old.setFolder(.init(name:" море ",parent:trip.id)))
        verify(!old.setFolder(.init(name:"А/Б")))
        verify(!old.setFolder(.init(id:trip.id,name:"Цикл",parent:sea.id)))
        old.notes[0].folderID = trip.id
        old.notes[1].folderID = sea.id
        let restored = try JSONDecoder().decode(MindSpace.self,from:JSONEncoder().encode(old))
        verify(restored.folderName(restored.notes[1].folderID) == "Личное / Путешествие / Море")
        verify(restored.layout.background == 0xFEFEFE)
        verify(old.setFolder(.init(name:"Море")))
        old.dissolveFolder(trip.id)
        verify(old.notes[0].folderID == nil && old.folderName(old.notes[1].folderID) == "Личное / Море 2")
        verify(MindIndex(old.notes).links == MindIndex(s.notes).links)
        let idx = MindIndex(s.notes)
        verify(idx.nodes.count == 5 && idx.links.count == 5 && idx.degree(b.id) == 2)
        verify(idx.missing[a.id] == ["План"] && idx.tags[a.id] == ["#поездки"])
        verify(idx.nearby(f.id,depth:2) == Set([a.id,b.id,d.id,f.id]))
        verify(!s.permitsParent(f.id,for:d.id))
        verify(s.notes.filter{$0.matches("гор Алиса")}.count == 1)
        var edit = b; edit.text = "Огонь"; s.upsert(edit)
        let json = try JSONEncoder().encode(s)
        let round = try JSONDecoder().decode(MindSpace.self,from:json)
        verify(round.notes[1].history.first?.text == "Берег")
        var renamed = s
        var next = b; next.title = "Огонь на скале"
        renamed.upsert(next)
        verify(MindIndex(renamed.notes).degree(b.id) == 2)
        renamed.upsert(MindNote(title:"Маяк"))
        verify(MindIndex(renamed.notes).degree(b.id) == 1)
        var twig = MindNote(title:"Деталь",branchOf:b.id)
        let leaf = MindNote(title:"Пример",branchOf:twig.id)
        let branchNotes = [leaf,twig,b]
        let index = MindIndex(branchNotes)
        verify(index.links.count == 2 && index.nearby(leaf.id,depth:2).count == 3)
        verify(!index.canBranch(b.id,under:leaf.id))
        verify(!index.canBranch(twig.id,under:twig.id))
        let graph = MindCloud(branchNotes,index:index,space:s)
        verify(graph.branches == [1,0] && graph.points[0].root == 2)
        verify(graph.points[1].children == 1 && graph.points[0].p == b.pin!)
        twig.branchOf = nil
        let separate = MindIndex([leaf,twig,b])
        verify(separate.nodes.count == 3 && separate.links.count == 1)
        verify(separate.nearby(b.id,depth:2) == Set([b.id]))
        var task = MindNote(title:"Пишу",due:Date().addingTimeInterval(-172800),recurrence:1)
        task.complete()
        verify(task.due! > Date() && task.status == 0)
        var cam = MindCamera(); cam.yaw = 0.6; cam.pitch = -0.75; cam.zoom = 2.4
        let p = b.pin!, step = SIMD2<Float>(0.43, -0.12)
        let moved = cam.project(cam.move(p,by:step)) - cam.project(p)
        verify(abs(moved.x-step.x) < 0.00001 && abs(moved.y-step.y) < 0.00001 && abs(moved.z) < 0.00001)
        let small = MindCloud(s.notes.filter(\.live),index:idx,space:s)
        verify(small.points[1].p == p && small.lines.count == 5)
        for i in 1...5000 {
            let node = MindNote(title:"Узел \(i)",text:"[[Узел \(i-1)]]",links:[.init(target:s.notes[i/2].id,label:"Пример")])
            s.notes.append(node)
        }
        let start = Date(), big = MindIndex(s.notes)
        let cloud = MindCloud(s.notes.filter(\.live),index:big,space:s)
        let duration = Date().timeIntervalSince(start)
        verify(cloud.points.count == 5005 && cloud.lines.count > 9900)
        var checksum: Float = 0
        let t = Date()
        for _ in 0..<120 {
            cam.yaw += 0.014
            for point in cloud.points { checksum += cam.project(point.p).z }
        }
        verify(checksum.isFinite && checksum > 0)
        print("Mind: \(cloud.points.count) nodes, \(cloud.lines.count) edges, index + layout \(duration)s, 120 projections \(Date().timeIntervalSince(t))s (no drawing)")
    }
}
