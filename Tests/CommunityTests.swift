import Foundation

extension CoreTests {
    static func testCommunity() throws {
        typealias Community = FlibustaCommunity
        let book = Community.Target.reviews("42")
        let page = """
        <span class="container_41"><b>Other</b><br>Unrelated</span>
        <span class="container_42" style="word-wrap:break-word;"><b><a href="/polka/show/7">Лена</a></b> в 11:24 / 16-05-2021, Оценка: хорошо<br>Книга &amp; герои.<br>Вторая строка.<script>run()</script><div></div><hr></span>
        <hr/><div id='newann' class=' withright clear-block'><table><tbody><tr><td><p>Оценки: 9, от 5 до 3, среднее  4.4</p></td></tr></tbody></table></div>
        <div id="sidebar-right"><span class="container_42"><b>Other</b><br>Unrelated</span></div>
        """
        let data = Community.parse(Data(page.utf8),target:book)
        precondition(data?.rating?.average == 4.4 && data?.rating?.count == 9)
        precondition(data?.posts.count == 1 && data?.posts.first?.author == "Лена")
        precondition(data?.posts.first?.text == "Книга & герои.\nВторая строка.")
        let single = Community.parse(Data("<div id='newann'><p>Оценки: 1:  5</p></div>".utf8),target:book)
        precondition(single?.rating?.average == 5 && single?.rating?.count == 1)
        let empty = Community.parse(Data("<div id='newann'><p></p></div>".utf8),target:book)
        precondition(empty != nil && empty?.rating == nil && empty?.posts.isEmpty == true)
        precondition(Community.parse(Data("<html>login</html>".utf8),target:book) == nil)
        precondition(Community.Target.reviews("../7").url() == nil && Community.Target.section("1?x").url() == nil)
        precondition(Community.Target.topic("3").url(page:2)?.absoluteString == "https://flibusta.is/node/3?page=2")
        let board = """
        <table id="forum-0" class="forum-table"><tr id="forum-list-2">
        <div class="name"><a href="/forum/2">Книги</a></div>
        <div class="num num-topics">17 </div></tr></table>
        """
        let listing = Community.parse(Data(board.utf8),target:.forum)
        precondition(listing?.links.first?.target == .section("2"))
        let subjects = """
        <li class="pager-next"><a href="/forum/2?page=1">Далее</a></li>
        <li class="pager-last last"><a href="https://example.org/forum/2?page=4">Последняя</a></li>
        <table id="forum-topic-2" class="forum-topics"><tr class="odd sticky-topic">
        <td class="title">Sticky: <a href="/node/7">Тема</a><a href="/node/7">1</a></td>
        <td class="replies"><div class="num num-replies">141</div></td></tr></table>
        """
        let list = Community.parse(Data(subjects.utf8),target:.section("2"))
        precondition(list?.links.count == 1 && list?.links.first?.target == .topic("7"))
        precondition(list?.next == 1 && list?.last == nil)
        let topic = """
        <div class="post-info clear-block"><div class="posted-on">27.11.2026</div></div>
        <div class="author-pane-line author-name">Иван</div>
        <div class="forum-post-panel-main clear-block"><div class="content">
        <p>Письмо <a href="/b/5">об авторе</a></p></div></div></div>
        <div class="forum-post-footer clear-block">Ссылки</div>
        """
        let thread = Community.parse(Data(topic.utf8),target:.topic("7"))
        precondition(thread?.posts.first?.text == "Письмо об авторе" && thread?.posts.first?.author == "Иван")
        print("Verified edition reviews and ratings, forum navigation, pagination and plain text")
    }
}
