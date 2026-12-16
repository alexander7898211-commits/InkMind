from reportlab.pdfgen.canvas import Canvas
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfbase import pdfmetrics
pdfmetrics.registerFont(TTFont("Test", "C:/Windows/Fonts/arial.ttf"))
page=Canvas('build/fixtures/Paper.pdf',pagesize=(490,680))
for n in range(3):
    page.setFont("Test",14)
    page.drawString(40,635,"ЗАГОЛОВОК КНИГИ")
    page.drawString(52,580,"На рассвете море отступило. На камнях осталась астро-")
    page.drawString(40,560,"лябия, вся в следах соли и мелких царапинах.")
    page.drawString(62,526,"Второй абзац. Корабль изменил курс, и на горизонте")
    page.drawString(40,506,"уже светился маяк.")
    page.drawString(240,35,str(n+1))
    page.showPage()
page.save()
