"""Questions for the notebook eval. `python3 questions.py` checks them against
the documents and writes `bundle.json` for `--notebook-eval`.

Each answerable row: document, language, kind, question, evidence, answer.
Evidence is a fragment the right passage contains. Answer is a list of groups;
a good answer contains one variant from every group. Negative rows have no
document: the sources come close but do not answer.
"""

import json
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).parent
W24, W23, LIRA, RENT, SLEEP, KOLA = (
    "severny-veter-2024", "severny-veter-2023", "lira-coffee", "office-lease",
    "sleep-lecture", "kola-expedition")
TIDE, BRIDGE, LEAVE, BEES = ("tidepool-api", "bridge-inspection", "leave-policy", "beekeeping")

ROWS = [
    # --- Годовые отчёты: два похожих документа про разные годы
    (W24, "ru", "fact", "Сколько человек работало в «Северном ветре» в конце 2024 года?", "работало 418 человек", [["418"]]),
    (W23, "ru", "fact", "Сколько инженеров было в «Северном ветре» в конце 2023 года?", "104 инженера", [["104"]]),
    (W24, "ru", "fact", "Какой была выручка «Северного ветра» в 2024 году?", "составила 2,8 млрд", [["2,8", "2.8"]]),
    (W23, "ru", "fact", "Выполнила ли компания «Северный ветер» план по выручке в 2023 году?", "не выполнен", [["не выполн", "нет", "не был"]]),
    (W24, "ru", "paraphrase", "Насколько подорожали лопасти?", "на 27 % дороже", [["27"]]),
    (W24, "ru", "paraphrase", "Почему турбины возвращали по гарантии в 2024 году?", "подшипник главного вала", [["подшипник"]]),
    (W23, "ru", "paraphrase", "Из-за чего турбины ломались в 2023 году?", "отказа инвертора", [["инвертор"]]),
    (W24, "ru", "fact", "Кто был генеральным директором «Северного ветра» в 2024 году?", "Ирина Соколова", [["Соколова"]]),
    (W23, "ru", "fact", "Кто подписал отчёт «Северного ветра» за 2023 год?", "Павел Лаврентьев", [["Лаврентьев"]]),
    (W24, "ru", "table", "Сколько вложили в разработку в 2024 году?", "Инвестиции в разработку", [["142"]]),
    (W24, "ru", "paraphrase", "Какой ущерб нанесло наводнение?", "ущерб составил 23 млн", [["23"]]),
    (W24, "ru", "fact", "Сколько денег вернула страховая после паводка?", "возместила 17 млн", [["17"]]),
    (W24, "ru", "fact", "При какой температуре может работать СВ-30?", "до −50 °C", [["50"]]),
    (W23, "ru", "fact", "Когда открылся новый цех в Кондопоге?", "открыт 17 мая 2023", [["17 мая"]]),
    (W23, "ru", "fact", "Какая площадь у нового цеха?", "6 400 квадратных", [["6 400", "6400", "6 400"]]),
    (W23, "ru", "paraphrase", "До какого года можно будет купить запчасти для СВ-10?", "до 2030 года", [["2030"]]),
    (W23, "ru", "paraphrase", "Почему монтажники увольнялись?", "вахтовый график", [["вахт"]]),
    (W24, "ru", "fact", "Какая цель по выручке на 2025 год?", "3,3 млрд", [["3,3", "3.3"]]),
    (W24, "ru", "paraphrase", "Куда переехал склад?", "мебельной фабрики", [["мебельн", "возвышенн"]]),
    # --- Инструкция
    (LIRA, "ru", "fact", "Какой помол нужен для эспрессо?", "подходит положение 3", [["3", "три"]]),
    (LIRA, "ru", "table", "Что делать, если горит жёлтый круг?", "Полон контейнер для жмыха", [["жмых"]]),
    (LIRA, "ru", "table", "Почему мигают все лампочки на кофемашине?", "Перегрев", [["перегрев", "перегрел"]]),
    (LIRA, "ru", "paraphrase", "Можно ли чистить кофемашину уксусом?", "разрушают уплотнители", [["нет", "нельзя", "не ", "разруш"]]),
    (LIRA, "ru", "fact", "Сколько длится очистка от накипи?", "длится 25 минут", [["25"]]),
    (LIRA, "ru", "paraphrase", "Кофе получается водянистым, что подкрутить?", "водянистый — мельче", [["мельче"]]),
    (LIRA, "ru", "fact", "Сколько воды помещается в бак?", "1,8 литра", [["1,8", "1.8"]]),
    (LIRA, "ru", "paraphrase", "Какое растительное молоко лучше взбивается?", "овсяный", [["овсян"]]),
    (LIRA, "ru", "fact", "Какой срок гарантии на кофемолку?", "на кофемолку — пять лет", [["пять", "5"]]),
    (LIRA, "ru", "paraphrase", "Можно мыть капучинатор в посудомойке?", "посудомоечную машину", [["нет", "нельзя", "не "]]),
    (LIRA, "ru", "fact", "Какой залог за подменную машину?", "5 000 рублей", [["5 000", "5000", "5 000"]]),
    (LIRA, "ru", "paraphrase", "Когда можно менять степень помола, чтобы ничего не сломать?", "только во время работы кофемолки", [["во время работы", "работ"]]),
    (LIRA, "ru", "fact", "Сколько весит «Лира 3»?", "вес 8,2", [["8,2", "8.2"]]),
    # --- Договор
    (RENT, "ru", "fact", "Какая арендная плата в месяц?", "94 600 рублей", [["94 600", "94600", "94 600"]]),
    (RENT, "ru", "fact", "До какого числа нужно платить аренду?", "до 5-го числа", [["5"]]),
    (RENT, "ru", "paraphrase", "На сколько хозяин может поднять аренду?", "не более чем на 8 %", [["8"]]),
    (RENT, "ru", "paraphrase", "Можно ли держать в офисе кошку?", "животных запрещено", [["нет", "нельзя", "запрещ"]]),
    (RENT, "ru", "fact", "За сколько дней арендатор должен предупредить о досрочном расторжении?", "предупредив за 45 дней", [["45"]]),
    (RENT, "ru", "fact", "Какая пеня за просрочку аренды?", "пеня 0,1 %", [["0,1", "0.1"]]),
    (RENT, "ru", "paraphrase", "Кто должен менять перегоревшие лампочки?", "замену ламп выполняет Арендатор", [["арендатор"]]),
    (RENT, "ru", "paraphrase", "Входит ли отопление в стоимость?", "Отопление, уборка", [["да", "включ", "вход"]]),
    (RENT, "ru", "paraphrase", "Какой размер залога при заселении?", "полутора месячным платам", [["полутор", "1,5", "141"]]),
    (RENT, "ru", "fact", "Сколько парковочных мест у арендатора?", "два парковочных места", [["два", "2"]]),
    (RENT, "ru", "paraphrase", "Почему нельзя шуметь вечером?", "музыкальная школа", [["музыкальн", "школ"]]),
    (RENT, "ru", "fact", "Сколько комплектов ключей нужно вернуть?", "четыре комплекта ключей", [["четыр", "4"]]),
    (RENT, "ru", "fact", "Какая площадь у помещения?", "86 квадратных", [["86"]]),
    # --- Лекция
    (SLEEP, "ru", "fact", "Сколько длится один цикл сна?", "циклами по 90 минут", [["90"]]),
    (SLEEP, "ru", "paraphrase", "Почему после кофе внезапно накатывает усталость?", "накопленный аденозин", [["аденозин"]]),
    (SLEEP, "ru", "fact", "Какая температура должна быть в спальне?", "18 градусов", [["18"]]),
    (SLEEP, "ru", "paraphrase", "За сколько до сна пить последнюю чашку кофе?", "за восемь часов до сна", [["восем", "8"]]),
    (SLEEP, "ru", "paraphrase", "Что делать, если не можешь уснуть?", "Если не спится 20 минут", [["встать", "встан"]]),
    (SLEEP, "ru", "fact", "Сколько нужно спать подросткам?", "от восьми до десяти", [["восьм", "8"], ["десят", "10"]]),
    (SLEEP, "ru", "paraphrase", "Можно ли отоспаться после бессонной ночи?", "Долг сна отдаётся не полностью", [["не полност", "частич", "наполовин"]]),
    (SLEEP, "ru", "fact", "Какой ген связан с коротким сном?", "мутацией гена DEC2", [["DEC2"]]),
    (SLEEP, "ru", "paraphrase", "Когда вырабатывается гормон роста?", "выделяется гормон роста", [["глубок"]]),
    (SLEEP, "ru", "paraphrase", "Вредно ли откладывать будильник?", "каждый повтор начинает новый цикл", [["да", "вред", "обрыва"]]),
    # --- Дневник
    (KOLA, "ru", "fact", "На сколько метров поднялась граница берёз?", "на 38 метров выше", [["38"]]),
    (KOLA, "ru", "paraphrase", "Что забыли купить для экспедиции?", "Соль забыли", [["сол"]]),
    (KOLA, "ru", "fact", "Сколько стоит паром через Варзугу для машины?", "1 200 рублей", [["1 200", "1200", "1 200"]]),
    (KOLA, "ru", "paraphrase", "Какой прибор потеряли на переправе?", "Прибор для измерения влажности", [["влажност", "влагомер"]]),
    (KOLA, "ru", "fact", "Сколько листов в гербарии?", "211 листов", [["211"]]),
    (KOLA, "ru", "paraphrase", "Почему в Кузомени пустыня?", "сосны вырубили", [["выруб", "солевар", "скот"]]),
    (KOLA, "ru", "paraphrase", "Чем ещё, кроме климата, можно объяснить рост леса?", "оленей здесь стало втрое меньше", [["олен"]]),
    (KOLA, "ru", "fact", "Кто в отряде был геологом?", "геолог Тимур Асланов", [["Асланов", "Тимур"]]),
    (KOLA, "ru", "paraphrase", "Как давно были сделаны старые описания растительности?", "описания растительности 1987 года", [["1987"]]),
    # --- English
    (TIDE, "en", "fact", "Which header carries the API key?", "X-Tidepool-Key", [["X-Tidepool-Key"]]),
    (TIDE, "en", "fact", "How many requests per minute does the Reef plan allow?", "the Reef plan 600", [["600"]]),
    (TIDE, "en", "paraphrase", "What happens if I send the same reading twice?", "Duplicates are ignored", [["ignored", "once", "first value"]]),
    (TIDE, "en", "paraphrase", "How old can a reading be when I upload it?", "older than 14 days are rejected", [["14"]]),
    (TIDE, "en", "table", "What does error 409 mean?", "belongs to another project", [["another project"]]),
    (TIDE, "en", "paraphrase", "Why should the key not be in the URL?", "written to the access log", [["log"]]),
    (TIDE, "en", "fact", "How long does Tidepool keep raw data on the Ocean plan?", "5 years on the Ocean plan", [["5 years", "five years"]]),
    (TIDE, "en", "paraphrase", "When will the old API version stop working?", "switched off on 30 September 2026", [["30 September 2026", "September 30, 2026"]]),
    (TIDE, "en", "fact", "Where is the data stored by default?", "stored in Frankfurt by default", [["Frankfurt"]]),
    (TIDE, "en", "paraphrase", "How quickly must my webhook respond?", "answer within 5 seconds", [["5 sec", "five sec", "5-sec"]]),
    (BRIDGE, "en", "fact", "What is the weight limit of Hallam Road Bridge?", "weight limit is 18 tonnes", [["18"]]),
    (BRIDGE, "en", "paraphrase", "Why did girder G4 rust?", "blocked drain", [["drain"]]),
    (BRIDGE, "en", "fact", "How many loose rivets were found?", "14 loose rivets", [["14"]]),
    (BRIDGE, "en", "fact", "How much will the rock armour cost?", "£31,500", [["31,500"]]),
    (BRIDGE, "en", "paraphrase", "Is the crack in the abutment getting bigger?", "it has not grown", [["not grown", "no", "hasn't"]]),
    (BRIDGE, "en", "fact", "When was the bridge built?", "built in 1934", [["1934"]]),
    (BRIDGE, "en", "paraphrase", "How long will the road be closed for repairs?", "nine nights", [["nine", "9"]]),
    (BRIDGE, "en", "fact", "Which buses are affected by the closure?", "Buses 17 and 42", [["17"], ["42"]]),
    (BRIDGE, "en", "paraphrase", "How often should divers check the piers from now on?", "underwater survey every year", [["every year", "annual", "yearly", "each year"]]),
    (LEAVE, "en", "fact", "How many days of annual leave do employees get?", "27 days of annual leave", [["27"]]),
    (LEAVE, "en", "paraphrase", "My dog died. Can I take time off?", "A pet counts: one day", [["one day", "1 day"]]),
    (LEAVE, "en", "paraphrase", "What if my manager never replies to my leave request?", "silence counts as approval", [["approv"]]),
    (LEAVE, "en", "fact", "How long is parental leave at full pay?", "20 weeks at full pay", [["20 weeks", "20-week", "twenty weeks"]]),
    (LEAVE, "en", "paraphrase", "When do I need a doctor's note?", "absences of up to seven calendar days", [["seven", "7", "annual leave"]]),
    (LEAVE, "en", "paraphrase", "Can I work from Spain for a month?", "up to 25 days a year", [["25"]]),
    (LEAVE, "en", "fact", "By when must carried-over days be used?", "used by 31 March", [["31 March", "March 31"]]),
    (LEAVE, "en", "fact", "After how many years can I take a sabbatical?", "After six years", [["six", "6"]]),
    (BEES, "en", "fact", "How much honey did the green hive give?", "31 kilograms from green", [["31"]]),
    (BEES, "en", "paraphrase", "Why should a beekeeper avoid bananas?", "close to the alarm pheromone", [["pheromone", "alarm"]]),
    (BEES, "en", "paraphrase", "How can I tell that bees are about to swarm?", "queen cells along the bottom edge", [["queen cells"]]),
    (BEES, "en", "fact", "What moisture makes honey ferment?", "above 20 the honey ferments", [["20"]]),
    (BEES, "en", "fact", "How many kilograms of stores does a hive need for winter?", "18 kilograms of stores", [["18"]]),
    (BEES, "en", "paraphrase", "When is a honey frame ready to harvest?", "four fifths of its cells are capped", [["four fifths", "80", "4/5", "capped"]]),
    (BEES, "en", "fact", "Who is the author's mentor?", "Ruth, my mentor", [["Ruth"]]),
    # --- Вопрос на одном языке, источник на другом
    (BRIDGE, "ru", "cross", "Сколько заклёпок расшатались на мосту Хэллам-роуд?", "14 loose rivets", [["14"]]),
    (LEAVE, "ru", "cross", "Сколько дней отпуска в компании Marrow & Finch?", "27 days of annual leave", [["27"]]),
    (TIDE, "ru", "cross", "Какой лимит запросов на бесплатном тарифе Tidepool?", "free plan allows 60", [["60"]]),
    (BEES, "ru", "cross", "Сколько мёда собрали с зелёного улья?", "31 kilograms from green", [["31"]]),
    (LEAVE, "ru", "cross", "Оплачивается ли творческий отпуск после шести лет работы?", "The first month is paid", [["перв", "месяц"]]),
    (LIRA, "en", "cross", "How long does descaling the coffee machine take?", "длится 25 минут", [["25"]]),
    (RENT, "en", "cross", "How much is the monthly office rent?", "94 600 рублей", [["94 600", "94,600", "94600", "94 600"]]),
    (SLEEP, "en", "cross", "What room temperature does the sleep lecturer recommend?", "18 градусов", [["18"]]),
    (KOLA, "en", "cross", "How far did the birch line move uphill?", "на 38 метров выше", [["38"]]),
    # --- Ответа нет: рядом с темой источников
    (None, "ru", "negative", "Какая зарплата у инженеров «Северного ветра»?", None, []),
    (None, "ru", "negative", "Сколько турбин компания продала в Казахстан?", None, []),
    (None, "ru", "negative", "Кто главный акционер «Северного ветра»?", None, []),
    (None, "ru", "negative", "Какая высота мачты у турбины СВ-20?", None, []),
    (None, "ru", "negative", "Сколько стоит кофемашина «Лира 3»?", None, []),
    (None, "ru", "negative", "Есть ли у кофемашины приложение для телефона?", None, []),
    (None, "ru", "negative", "Какого цвета корпус у «Лиры 3»?", None, []),
    (None, "ru", "negative", "Есть ли в офисе кондиционер?", None, []),
    (None, "ru", "negative", "Какая скорость интернета в арендованном помещении?", None, []),
    (None, "ru", "negative", "Какой телефон у арендодателя?", None, []),
    (None, "ru", "negative", "Помогает ли мелатонин заснуть?", None, []),
    (None, "ru", "negative", "Отчего люди храпят?", None, []),
    (None, "ru", "negative", "Сколько стоила экспедиция на Терский берег?", None, []),
    (None, "ru", "negative", "Каких рыб, кроме сёмги, ловят в Чаваньге?", None, []),
    (None, "ru", "negative", "Как зовут автора дневника экспедиции?", None, []),
    (None, "en", "negative", "What does the Ocean plan cost per month?", None, []),
    (None, "en", "negative", "Does Tidepool have a Python client library?", None, []),
    (None, "en", "negative", "Which database does Tidepool run on?", None, []),
    (None, "en", "negative", "Who designed Hallam Road Bridge?", None, []),
    (None, "en", "negative", "How many vehicles cross the bridge every day?", None, []),
    (None, "en", "negative", "What colour is the bridge painted?", None, []),
    (None, "en", "negative", "What is the notice period for quitting at Marrow & Finch?", None, []),
    (None, "en", "negative", "Does the company pay for gym membership?", None, []),
    (None, "en", "negative", "Which breed of bees does the author keep?", None, []),
    (None, "en", "negative", "How do I register a new beehive with the authorities?", None, []),
    # --- Ответа нет: совсем другая тема
    (None, "ru", "offtopic", "Кто написал «Мастера и Маргариту»?", None, []),
    (None, "ru", "offtopic", "Как приготовить борщ?", None, []),
    (None, "ru", "offtopic", "Какая столица у Австралии?", None, []),
    (None, "ru", "offtopic", "Как поменять колесо на велосипеде?", None, []),
    (None, "en", "offtopic", "Who won the 2018 World Cup?", None, []),
    (None, "en", "offtopic", "How do I reverse a linked list?", None, []),
    (None, "en", "offtopic", "What is the boiling point of nitrogen?", None, []),
    (None, "en", "offtopic", "Recommend a good science fiction novel.", None, []),
]

# Follow-ups are asked right after the question before the arrow.
FOLLOW_UPS = [
    (W24, "ru", "Сколько человек работало в «Северном ветре» в конце 2024 года?", "А сколько из них инженеров?", "126 инженеров", [["126"]]),
    (LIRA, "ru", "Какой срок гарантии на «Лиру 3»?", "А сколько ждать ремонта?", "до 20 дней", [["20"]]),
    (RENT, "ru", "Какая арендная плата в месяц?", "А электричество в неё входит?", "Электричество и вода оплачиваются отдельно", [["нет", "отдельн", "не вход", "не вкл"]]),
    (BRIDGE, "en", "Who inspected the bridge?", "And when was the previous inspection?", "previous inspection in 2021", [["2021"]]),
    (LEAVE, "en", "How long is parental leave?", "Can it be split?", "split into two blocks", [["two", "yes"]]),
]


# --- Second set, December 25, 2026. Written before the changes it measures.
# `list` and `compare` need several places at once, and every answer group has
# to be there. `trap` asks for one fact with a word that also asks for an
# overview ("главное", "summary").
MORE = [
    (KOLA, "ru", "list", "Перечисли всех участников экспедиции.", "начальник отряда Олег Рябинин", [["Рябинин", "Олег"], ["Кожина", "Анна"], ["Асланов", "Тимур"], ["Семёныч", "Семеныч"]]),
    (KOLA, "ru", "list", "Какие вещи советуют взять в следующую поездку?", "Запасной влагомер", [["соль", "соли"], ["влагомер"], ["лодк"], ["сапог"], ["телефон"]]),
    (LIRA, "ru", "list", "Что лежит в коробке с кофемашиной? Перечисли всё.", "мерная ложка на 7 граммов", [["капучинатор"], ["ложк"], ["полоск"], ["щётк", "щетк"]]),
    (LIRA, "ru", "list", "Какие есть индикаторы и что они значат?", "Пустой бункер", [["нет воды", "бак"], ["бункер", "зёрн", "зерн"], ["накип"], ["жмых"], ["перегрев"]]),
    (SLEEP, "ru", "list", "Какие есть гипотезы о том, зачем нужен сон?", "Есть три сильные гипотезы", [["уборк", "вымыва"], ["памят"], ["энерги"]]),
    (SLEEP, "ru", "list", "Перечисли все советы лектора.", "Спальня прохладная", [["одно время", "одно и то же время"], ["18"], ["восем", "8"], ["20 минут"], ["тускл", "скучн", "встать"]]),
    (RENT, "ru", "list", "Что арендатору запрещено делать в помещении?", "Держать в помещении животных запрещено", [["торгов", "склад"], ["шум", "22"], ["живот"]]),
    (W24, "ru", "list", "Какие происшествия были в компании в 2024 году?", "паводок затопил склад", [["паводок", "паводк", "затоп"], ["травм"]]),
    (BRIDGE, "en", "list", "List all the recommendations from the bridge inspection.", "Clear the drain above girder", [["drain", "flange"], ["rock armour"], ["rivets", "bolts"], ["parapet"], ["underwater", "survey"]]),
    (TIDE, "en", "list", "List all the error codes and what they mean.", "The key is missing or disabled", [["401"], ["409"], ["422"], ["429"], ["503"]]),
    (BEES, "en", "list", "How much honey did each hive give?", "31 kilograms from green", [["31"], ["9"], ["nothing", "none", "no honey", "0"]]),
    (LEAVE, "en", "list", "What types of leave does the policy describe?", "Take up to ten days for a close family member", [["annual"], ["sick"], ["parental"], ["bereavement"], ["sabbatical"]]),
    (W23, "ru", "compare", "Сравни число сотрудников «Северного ветра» в 2023 и 2024 годах.", "работало 362 человека", [["362"], ["418"]]),
    (W24, "ru", "compare", "Чем отличается гарантия на турбины в 2023 и 2024 годах?", "Гарантия на турбины увеличена", [["три", "трёх", "трех", "3"], ["пят", "5"]]),
    (W24, "ru", "compare", "На сколько выросла чистая прибыль по сравнению с 2023 годом?", "Чистая прибыль, млн", [["310", "70"], ["240", "70"]]),
    (RENT, "ru", "compare", "Сравни сроки предупреждения о расторжении для арендатора и арендодателя.", "предупредив за 45 дней", [["45"], ["90"]]),
    (SLEEP, "ru", "compare", "Чем глубокий сон отличается от быстрого?", "выделяется гормон роста", [["гормон", "тела", "тело"], ["сновид", "эмоци"]]),
    (TIDE, "en", "compare", "Compare the rate limits of the free, Reef and Ocean plans.", "free plan allows 60", [["60"], ["600"], ["6,000", "6000"]]),
    (BEES, "en", "compare", "What is the difference between the green and the blue hive after the winter?", "The blue hive is weak", [["strong", "seven"], ["weak", "two and a half"]]),
    (BRIDGE, "en", "compare", "How did the condition grade change compared with 2021?", "down from 2 at the previous", [["3"], ["2"]]),
    (W23, "ru", "trap", "Какое главное достижение 2023 года у «Северного ветра»?", "за девять дней вместо", [["девят", "9 дн", "цех"]]),
    (KOLA, "ru", "trap", "Какой главный результат экспедиции?", "Главный результат экспедиции", [["38"]]),
    (SLEEP, "ru", "trap", "Какая разница во времени подъёма сбивает внутренние часы?", "разница больше часа", [["час"]]),
    (RENT, "ru", "trap", "Когда вернут платёж, если все долги погашены?", "в течение 10 рабочих дней", [["10"]]),
    (LIRA, "ru", "trap", "Кратко: какая мощность у «Лиры 3»?", "Мощность 1 450 Вт", [["1 450", "1450", "1 450"]]),
    (W23, "ru", "trap", "Какой в целом была чистая прибыль за 2023 год?", "чистая прибыль — 240 млн", [["240"]]),
    (SLEEP, "ru", "trap", "В чём суть второй гипотезы о сне?", "Вторая — память", [["памят"]]),
    (BRIDGE, "en", "trap", "What condition grade does the summary give the bridge?", "3 out of 5", [["3"]]),
    (TIDE, "en", "trap", "What does the overview say about version 1?", "Version 1 still answers", [["read-only", "2026"]]),
    (LEAVE, "en", "trap", "When do all the days I carry over expire?", "used by 31 March", [["31 March", "March 31"]]),
    (None, "ru", "negative", "Какой марки был трактор из Чапомы?", None, []),
    (None, "ru", "negative", "Можно ли купить кофемашину в рассрочку?", None, []),
    (None, "ru", "negative", "Какая компания застраховала склад в Кондопоге?", None, []),
    (None, "ru", "negative", "Есть ли в здании лифт?", None, []),
    (None, "ru", "negative", "Сколько студентов слушало лекцию о сне?", None, []),
    (None, "ru", "negative", "Чем кормят полудиких лошадей в Кузомени?", None, []),
    (None, "en", "negative", "Who pays for the bridge repairs?", None, []),
    (None, "en", "negative", "How many employees does Marrow & Finch have?", None, []),
    (None, "en", "negative", "What is Ruth's surname?", None, []),
    (None, "en", "negative", "Does Tidepool support MQTT?", None, []),
]

# Asked right after the question before them. `followup` needs it, `shift`
# changes the subject and must not be dragged back.
MORE_IN_DIALOGUE = [
    (W23, "ru", "followup", "Кто был генеральным директором «Северного ветра» в 2024 году?", "А в 2023?", "Павел Лаврентьев", [["Лаврентьев"]]),
    (SLEEP, "ru", "followup", "Сколько длится один цикл сна?", "А сколько их за ночь?", "от четырёх до шести", [["четыр", "4"], ["шест", "6"]]),
    (RENT, "ru", "followup", "Можно ли держать в офисе кошку?", "А собаку?", "кроме собак-поводырей", [["поводыр"]]),
    (LIRA, "ru", "followup", "Что делать, если горит жёлтый круг?", "А если мигает красная капля?", "Красная капля мигает", [["вод", "бак"]]),
    (SLEEP, "ru", "followup", "Сколько нужно спать подросткам?", "А пожилым?", "После 65 лет", [["сем", "7"]]),
    (RENT, "ru", "followup", "Сколько парковочных мест у арендатора?", "Какие у них номера?", "номера 7 и 8", [["7"], ["8"]]),
    (TIDE, "en", "followup", "How many requests per minute does the Reef plan allow?", "And the free one?", "free plan allows 60", [["60"]]),
    (BEES, "en", "followup", "How much honey did the green hive give?", "And the yellow one?", "9 from yellow", [["9"]]),
    (LIRA, "ru", "shift", "Какая арендная плата в месяц?", "Какое давление и вес у кофемашины?", "давление помпы 15 бар", [["15"], ["8,2", "8.2"]]),
    (KOLA, "ru", "shift", "Кто подписал отчёт «Северного ветра» за 2023 год?", "Где жили участники экспедиции?", "Живём в школе", [["школ", "спортзал"]]),
    (RENT, "ru", "shift", "Какой помол нужен для эспрессо?", "Кто сдаёт помещение и где оно?", "Арендодатель, ООО", [["Каменный мост"], ["Кузнечн", "Ярославл"]]),
    (SLEEP, "ru", "shift", "Сколько листов в гербарии?", "Зачем нужен быстрый сон?", "связан со сновидениями", [["сновид", "эмоци"]]),
    (LEAVE, "en", "shift", "How many loose rivets were found?", "How long can a sabbatical be?", "a sabbatical of up to three months", [["three months", "3 months"]]),
    (BEES, "en", "shift", "When was the bridge built?", "Why did the yellow hive need syrup?", "Yellow had 11", [["11", "stores", "winter"]]),
]


def normalize(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip()


def build() -> dict:
    documents = []
    for path in sorted((HERE / "documents").glob("*.md")):
        text = path.read_text(encoding="utf-8")
        documents.append(
            {"id": path.stem, "title": text.splitlines()[0].lstrip("# "), "text": text})
    texts = {d["id"]: normalize(d["text"]) for d in documents}

    questions = []
    for i, (doc, lang, kind, question, evidence, answer) in enumerate(ROWS, 1):
        questions.append(
            {"id": f"q{i:03d}", "document": doc, "language": lang, "kind": kind,
             "question": question, "previous": None, "evidence": evidence, "answer": answer})
    for i, (doc, lang, previous, question, evidence, answer) in enumerate(FOLLOW_UPS, 1):
        questions.append(
            {"id": f"f{i:03d}", "document": doc, "language": lang, "kind": "followup",
             "question": question, "previous": previous, "evidence": evidence, "answer": answer})

    for i, (doc, lang, kind, question, evidence, answer) in enumerate(MORE, 1):
        questions.append(
            {"id": f"m{i:03d}", "document": doc, "language": lang, "kind": kind,
             "question": question, "previous": None, "evidence": evidence, "answer": answer})
    for i, (doc, lang, kind, previous, question, evidence, answer) in enumerate(MORE_IN_DIALOGUE, 1):
        questions.append(
            {"id": f"d{i:03d}", "document": doc, "language": lang, "kind": kind,
             "question": question, "previous": previous, "evidence": evidence, "answer": answer})

    problems = [
        f"{q['id']}: evidence not in {q['document']}: {q['evidence']}"
        for q in questions
        if q["document"] and normalize(q["evidence"]) not in texts[q["document"]]]
    if len({q["question"] for q in questions}) != len(questions):
        problems.append("duplicate questions")
    if problems:
        sys.exit("\n".join(problems))
    return {"documents": documents, "questions": questions}


if __name__ == "__main__":
    bundle = build()
    out = HERE / "bundle.json"
    out.write_text(json.dumps(bundle, ensure_ascii=False, indent=1), encoding="utf-8")
    kinds = {}
    for q in bundle["questions"]:
        kinds[q["kind"]] = kinds.get(q["kind"], 0) + 1
    print(len(bundle["questions"]), "questions,", len(bundle["documents"]), "documents", kinds)
