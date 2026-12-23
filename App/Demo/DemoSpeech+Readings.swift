#if DEBUG
extension DemoSpeech {
    /// The invented streamers' lines in the languages the app speaks and in the six more its listing
    /// is written in, for pictures of subtitles in each of them.
    static let readings: [String: [String: String]] = [
        "ar": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "حسنًا، الآن نخفّف النار، ومن هنا لا أحد يلمس الأرز.",
            "Mi abuela me mataba si lo removía, en serio.": "كانت جدتي ستقتلني لو حرّكته، بجد.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "يسألونني إن كان يمكن إضافة التشوريزو. نعم يمكن، لن يمنعكم أحد.",
            "Pero no se lo digan a nadie de Valencia.": "لكن لا تخبروا أحدًا من فالنسيا.",
            "¡Miren ese color!": "انظروا إلى هذا اللون!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "حمّصت الزعفران قبلها بدقيقة، لهذا رائحته هكذا.",
            "Ahora viene la parte difícil: no hacer nada.": "الآن يأتي الجزء الصعب: ألّا نفعل شيئًا.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "اثنتا عشرة دقيقة، وفي أثنائها أحكي لكم ما حدث في السوق.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "بائع الروبيان صار يعرفني، يحتفظ لي بالجيد ويوبّخني إن تأخرت.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "هل تسمعون هذا؟ هذا الصوت الخفيف هو القشرة وهي تتكوّن."
        ],
        "da": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Okay, nu skruer vi ned for varmen, og herfra rører ingen ved risene.",
            "Mi abuela me mataba si lo removía, en serio.": "Min bedstemor ville have slået mig ihjel, hvis jeg havde rørt i dem, seriøst.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Folk spørger, om man kan komme chorizo i. Altså, det kan man, ingen stopper dig.",
            "Pero no se lo digan a nadie de Valencia.": "Men sig det ikke til nogen fra Valencia.",
            "¡Miren ese color!": "Se lige den farve!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Safranen ristede jeg et minut før, det er derfor, det dufter sådan.",
            "Ahora viene la parte difícil: no hacer nada.": "Nu kommer det svære: at lade være med at gøre noget.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Tolv minutter, og imens fortæller jeg jer, hvad der skete på markedet.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Manden med rejerne kender mig efterhånden, han gemmer de gode til mig og skælder ud, når jeg kommer for sent.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Hører I det? Den lille lyd er skorpen, der dannes."
        ],
        "de": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Okay, jetzt drehen wir die Hitze runter, und ab hier fasst keiner mehr den Reis an.",
            "Mi abuela me mataba si lo removía, en serio.": "Meine Oma hätte mich umgebracht, wenn ich darin gerührt hätte, echt.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Ihr fragt, ob da Chorizo reindarf. Na ja, hält euch keiner auf.",
            "Pero no se lo digan a nadie de Valencia.": "Sagt das bloß niemandem aus Valencia.",
            "¡Miren ese color!": "Guckt euch die Farbe an!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Den Safran habe ich eine Minute vorher geröstet, deshalb duftet das so.",
            "Ahora viene la parte difícil: no hacer nada.": "Jetzt kommt der schwere Teil: nichts tun.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Zwölf Minuten, und so lange erzähle ich euch, was auf dem Markt passiert ist.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Der Garnelenmann kennt mich schon, hebt mir die guten auf und schimpft, wenn ich zu spät komme.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Hört ihr das? Dieses Knistern ist die Kruste, die sich bildet."
        ],
        "es": [
            "今日ね、駅でずっと探してたお茶を見つけたんですよ。": "Hoy, en la estación, encontré el té que tanto buscaba.",
            "もう二年くらい探してたやつです。": "Llevaba unos dos años detrás de él.",
            "で、うれしくて三つも買ったら、家に着く前に一つ落としました。": "Y de la alegría compré tres, y se me cayó uno antes de llegar a casa.",
            "笑わないでくださいよ、本当に。": "Nada de reírse, en serio.",
            "でも缶はちょっとへこんだだけで、中身は無事でした。": "La lata solo se abolló un poco, y el té está bien.",
            "じゃあ、一緒に開けてみましょう。": "Pues vamos a abrirlo juntos.",
            "わあ、香りがもう全然違う。": "¡Guau, huele increíble!",
            "お湯は少し冷ましてから、ゆっくり入れますね。": "Dejo que el agua se enfríe un poco y luego la echo despacio.",
            "雨の音とお茶って、最高じゃないですか。": "La lluvia y un té, ¿hay algo mejor?"
        ],
        "fi": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Okei, nyt laitetaan liekki pienemmälle, eikä riisiin enää kosketa.",
            "Mi abuela me mataba si lo removía, en serio.": "Mummoni olisi tappanut minut, jos olisin sekoittanut sitä, oikeasti.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Minulta kysytään, voiko siihen laittaa chorizoa. No, kukaan ei estä.",
            "Pero no se lo digan a nadie de Valencia.": "Älkää vain kertoko kenellekään valencialaiselle.",
            "¡Miren ese color!": "Katsokaa tuota väriä!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Paahdoin sahramin minuuttia aiemmin, siksi se tuoksuu näin.",
            "Ahora viene la parte difícil: no hacer nada.": "Nyt tulee vaikein osa: ei tehdä mitään.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Kaksitoista minuuttia, ja sillä välin kerron, mitä torilla tapahtui.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Katkarapukauppias tuntee minut jo, säästää minulle parhaat ja toruu, jos myöhästyn.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Kuuletteko? Tuo pieni ääni on riisin rapea pohja, joka on syntymässä."
        ],
        "fr": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Bon, maintenant on baisse le feu, et plus personne ne touche au riz.",
            "Mi abuela me mataba si lo removía, en serio.": "Ma grand-mère m'aurait tué si je l'avais remué, sérieusement.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "On me demande si on peut y mettre du chorizo. Bon, personne ne vous en empêchera.",
            "Pero no se lo digan a nadie de Valencia.": "Mais ne le dites à personne de Valence.",
            "¡Miren ese color!": "Regardez cette couleur !",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Le safran, je l'ai grillé une minute avant, c'est pour ça que ça sent si bon.",
            "Ahora viene la parte difícil: no hacer nada.": "Et maintenant, la partie difficile : ne rien faire.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Douze minutes, et pendant ce temps je vous raconte ce qui s'est passé au marché.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Le monsieur des crevettes me connaît, il me garde les bonnes et me gronde quand j'arrive en retard.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Vous entendez ? Ce petit bruit, c'est la croûte qui se forme."
        ],
        "id": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Oke, sekarang kita kecilkan apinya, dan mulai dari sini berasnya jangan disentuh lagi.",
            "Mi abuela me mataba si lo removía, en serio.": "Nenek saya bisa marah besar kalau saya aduk, serius.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Ada yang tanya, boleh ditambah chorizo atau tidak. Ya boleh, tidak ada yang melarang.",
            "Pero no se lo digan a nadie de Valencia.": "Asal jangan bilang ke orang Valencia.",
            "¡Miren ese color!": "Lihat warnanya!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Safronnya saya sangrai semenit sebelumnya, makanya wanginya begini.",
            "Ahora viene la parte difícil: no hacer nada.": "Sekarang bagian yang sulit: tidak melakukan apa-apa.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Dua belas menit, sambil menunggu saya ceritakan kejadian di pasar.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Bapak penjual udang sudah kenal saya, dia simpankan yang bagus dan mengomel kalau saya telat.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Kalian dengar itu? Bunyi kecil itu keraknya sedang terbentuk."
        ],
        "it": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Allora, adesso abbassiamo il fuoco, e da qui in poi nessuno tocca il riso.",
            "Mi abuela me mataba si lo removía, en serio.": "Mia nonna mi avrebbe ucciso se l'avessi mescolato, sul serio.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Mi chiedono se ci si può mettere il chorizo. Beh, nessuno ve lo impedisce.",
            "Pero no se lo digan a nadie de Valencia.": "Basta che non lo diciate a nessuno di Valencia.",
            "¡Miren ese color!": "Guardate che colore!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Lo zafferano l'ho tostato un minuto prima, ecco perché profuma così.",
            "Ahora viene la parte difícil: no hacer nada.": "Adesso arriva la parte difficile: non fare niente.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Dodici minuti, e intanto vi racconto cosa è successo al mercato.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Il signore dei gamberi ormai mi conosce, mi tiene da parte quelli buoni e mi sgrida se arrivo tardi.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Sentite? Quel rumorino è la crosticina che si forma."
        ],
        "ja": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "さあ、火を弱めたら、もうお米には触りませんよ。",
            "Mi abuela me mataba si lo removía, en serio.": "かき混ぜようものなら、おばあちゃんに本気で怒られました。",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "チョリソーを入れてもいいかって聞かれるんですけど、まあ、誰も止めませんよ。",
            "Pero no se lo digan a nadie de Valencia.": "でも、バレンシアの人には内緒ですよ。",
            "¡Miren ese color!": "見てください、この色！",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "サフランは一分前に炒っておいたんです。だからこの香り。",
            "Ahora viene la parte difícil: no hacer nada.": "ここからが難しいところ。何もしないこと。",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "十二分。その間に、市場であったことを話しますね。",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "エビ屋のおじさんはもう私を覚えていて、いいのを取っておいてくれるし、遅れると叱られます。",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "聞こえますか？あの小さな音、おこげができている音です。"
        ],
        "ko": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "자, 이제 불을 줄이고, 지금부터 쌀은 건드리지 않아요.",
            "Mi abuela me mataba si lo removía, en serio.": "저었다가는 우리 할머니한테 혼쭐났을 거예요, 진짜로요.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "초리소 넣어도 되냐고들 물어보시는데, 뭐, 아무도 안 말려요.",
            "Pero no se lo digan a nadie de Valencia.": "근데 발렌시아 사람한테는 말하지 마세요.",
            "¡Miren ese color!": "이 색 좀 보세요!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "사프란은 1분 전에 볶아 뒀어요. 그래서 이런 향이 나는 거예요.",
            "Ahora viene la parte difícil: no hacer nada.": "이제 어려운 부분이에요. 아무것도 안 하기.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "12분이에요. 그동안 시장에서 있었던 얘기 해 드릴게요.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "새우 파시는 아저씨가 이제 저를 알아보세요. 좋은 걸 따로 챙겨 주시고, 늦으면 혼내시고요.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "들리세요? 저 작은 소리가 누룽지 생기는 소리예요."
        ],
        "nb": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Ok, nå skrur vi ned varmen, og herfra er det ingen som rører risen.",
            "Mi abuela me mataba si lo removía, en serio.": "Bestemoren min hadde drept meg hvis jeg hadde rørt i den, seriøst.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Folk spør om man kan ha i chorizo. Altså, det kan man, ingen stopper deg.",
            "Pero no se lo digan a nadie de Valencia.": "Men ikke si det til noen fra Valencia.",
            "¡Miren ese color!": "Se på den fargen!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Safranen ristet jeg et minutt før, det er derfor det lukter sånn.",
            "Ahora viene la parte difícil: no hacer nada.": "Nå kommer det vanskelige: å ikke gjøre noe.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Tolv minutter, og i mellomtiden forteller jeg dere hva som skjedde på markedet.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Rekemannen kjenner meg nå, han sparer de gode til meg og kjefter når jeg kommer for sent.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Hører dere det? Den lille lyden er skorpen som danner seg."
        ],
        "pl": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "No dobra, zmniejszamy ogień i od teraz nikt nie rusza ryżu.",
            "Mi abuela me mataba si lo removía, en serio.": "Babcia by mnie zabiła, gdybym to mieszał, serio.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Pytacie, czy można dać chorizo. Można, nikt wam nie zabroni.",
            "Pero no se lo digan a nadie de Valencia.": "Tylko nikomu z Walencji tego nie mówcie.",
            "¡Miren ese color!": "Spójrzcie na ten kolor!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Szafran podprażony minutę wcześniej, dlatego tak pachnie.",
            "Ahora viene la parte difícil: no hacer nada.": "A teraz najtrudniejsza część: nic nie robić.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Dwanaście minut, a w międzyczasie opowiem wam, co się działo na targu.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Pan od krewetek już mnie zna, odkłada mi te dobre i beszta mnie, gdy się spóźnię.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Słyszycie? Ten cichy dźwięk to tworząca się skorupka."
        ],
        "pt-BR": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Certo, agora baixamos o fogo, e daqui em diante ninguém mexe no arroz.",
            "Mi abuela me mataba si lo removía, en serio.": "Minha avó me matava se eu mexesse, sério.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Perguntam se dá para pôr chorizo. Olha, dá, ninguém vai te impedir.",
            "Pero no se lo digan a nadie de Valencia.": "Só não contem para ninguém de Valência.",
            "¡Miren ese color!": "Olhem essa cor!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Torrei o açafrão um minuto antes, por isso o cheiro está assim.",
            "Ahora viene la parte difícil: no hacer nada.": "Agora vem a parte difícil: não fazer nada.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Doze minutos, e enquanto isso eu conto o que aconteceu no mercado.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "O moço dos camarões já me conhece, guarda os bons para mim e me dá bronca quando me atraso.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Estão ouvindo? Esse barulhinho é a crostinha se formando."
        ],
        "ru": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Так, теперь убавляем огонь, и дальше рис никто не трогает.",
            "Mi abuela me mataba si lo removía, en serio.": "За помешивание бабушка меня бы убила, серьёзно.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Спрашивают, можно ли добавить чоризо. Ну, можно, никто не запретит.",
            "Pero no se lo digan a nadie de Valencia.": "Только не говорите никому из Валенсии.",
            "¡Miren ese color!": "Посмотрите, какой цвет!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Шафран я подсушиваю за минуту до этого, потому так и пахнет.",
            "Ahora viene la parte difícil: no hacer nada.": "А теперь самое сложное: ничего не делать.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Двенадцать минут, а пока расскажу, что случилось на рынке.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Продавец креветок меня уже знает: откладывает хорошие и ругает, если я опаздываю.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Слышите? Это потрескивает корочка."
        ],
        "sv": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Okej, nu sänker vi värmen, och från och med nu rör ingen riset.",
            "Mi abuela me mataba si lo removía, en serio.": "Min mormor hade dödat mig om jag hade rört i det, på riktigt.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Folk frågar om man kan ha i chorizo. Visst, det går, ingen stoppar dig.",
            "Pero no se lo digan a nadie de Valencia.": "Men säg det inte till någon från Valencia.",
            "¡Miren ese color!": "Titta på den färgen!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Saffranet rostade jag en minut innan, det är därför det doftar så.",
            "Ahora viene la parte difícil: no hacer nada.": "Nu kommer den svåra delen: att inte göra någonting.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Tolv minuter, och under tiden berättar jag vad som hände på marknaden.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Räkhandlaren känner mig vid det här laget, sparar de fina åt mig och skäller när jag kommer för sent.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Hör ni? Det där lilla ljudet är skorpan som bildas."
        ],
        "th": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "เอาล่ะ ทีนี้ลดไฟลง แล้วจากนี้ห้ามใครแตะข้าวอีก",
            "Mi abuela me mataba si lo removía, en serio.": "ถ้าคนข้าว คุณย่าต้องเอาตายแน่ จริง ๆ นะ",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "มีคนถามว่าใส่โชริโซได้ไหม ก็ใส่ได้ ไม่มีใครห้ามหรอก",
            "Pero no se lo digan a nadie de Valencia.": "แต่อย่าไปบอกคนบาเลนเซียเชียวนะ",
            "¡Miren ese color!": "ดูสีนี่สิ!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "หญ้าฝรั่นนี่คั่วไว้ก่อนหนึ่งนาที กลิ่นถึงได้หอมแบบนี้",
            "Ahora viene la parte difícil: no hacer nada.": "ทีนี้ก็ถึงช่วงยากแล้ว คือไม่ต้องทำอะไรเลย",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "สิบสองนาที ระหว่างนี้จะเล่าเรื่องที่ตลาดให้ฟัง",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "ลุงขายกุ้งรู้จักกันแล้ว เก็บตัวดี ๆ ไว้ให้ แล้วก็ดุทุกทีที่ไปสาย",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "ได้ยินไหม เสียงเบา ๆ นั่นคือข้าวก้นกระทะกำลังกรอบ"
        ],
        "tr": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Peki, şimdi ateşi kısıyoruz ve bundan sonra pirince kimse dokunmuyor.",
            "Mi abuela me mataba si lo removía, en serio.": "Karıştırsam anneannem beni öldürürdü, cidden.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Chorizo konur mu diye soruyorlar. Konur tabii, kimse engel olmaz.",
            "Pero no se lo digan a nadie de Valencia.": "Yeter ki Valensiyalı birine söylemeyin.",
            "¡Miren ese color!": "Şu renge bakın!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Safranı bir dakika önce kavurdum, o yüzden böyle kokuyor.",
            "Ahora viene la parte difícil: no hacer nada.": "Şimdi zor kısım geliyor: hiçbir şey yapmamak.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "On iki dakika, bu arada size pazarda olanları anlatayım.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Karidesçi artık beni tanıyor, iyilerini bana ayırıyor, geç kalınca da azarlıyor.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Duyuyor musunuz? O hafif ses, dipte oluşan kıtır tabaka."
        ],
        "vi": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "Rồi, giờ mình hạ lửa xuống, và từ đây không ai đụng vào cơm nữa nhé.",
            "Mi abuela me mataba si lo removía, en serio.": "Bà mình mà thấy mình đảo cơm là mình chết chắc, thật đấy.",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "Mọi người hỏi có cho chorizo vào được không. Được chứ, chẳng ai cấm cả.",
            "Pero no se lo digan a nadie de Valencia.": "Chỉ là đừng kể với ai ở Valencia nhé.",
            "¡Miren ese color!": "Nhìn màu này xem!",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "Nghệ tây mình rang trước đó một phút, nên mới thơm thế này.",
            "Ahora viene la parte difícil: no hacer nada.": "Giờ đến phần khó nhất: không làm gì cả.",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "Mười hai phút, trong lúc chờ mình kể chuyện ở chợ cho nghe.",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "Chú bán tôm quen mình rồi, để dành con ngon cho mình, mà đến muộn là chú mắng.",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "Nghe thấy không? Tiếng lách tách đó là lớp cháy đang hình thành."
        ],
        "zh-Hans": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "好，现在把火调小，从这儿开始谁也别碰米饭。",
            "Mi abuela me mataba si lo removía, en serio.": "我要是搅了，我奶奶非骂死我不可，真的。",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "有人问能不能放西班牙香肠。能放啊，没人拦你。",
            "Pero no se lo digan a nadie de Valencia.": "就是别让瓦伦西亚人知道。",
            "¡Miren ese color!": "看这颜色！",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "藏红花是我一分钟前烤过的，所以才这么香。",
            "Ahora viene la parte difícil: no hacer nada.": "现在是最难的部分：什么都不做。",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "十二分钟，趁这会儿我跟你们讲讲市场上的事。",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "卖虾的大叔已经认得我了，好的都给我留着，我去晚了还要挨他说。",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "听到了吗？那个小小的声音，就是锅巴正在形成。"
        ],
        "zh-Hant": [
            "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.": "好，現在把火轉小，從這裡開始誰都別碰米飯。",
            "Mi abuela me mataba si lo removía, en serio.": "我要是攪了，我奶奶一定罵死我，真的。",
            "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.": "有人問能不能放西班牙香腸。可以啊，沒人攔你。",
            "Pero no se lo digan a nadie de Valencia.": "只是別讓瓦倫西亞人知道。",
            "¡Miren ese color!": "看這顏色！",
            "El azafrán lo tosté un minuto antes, por eso huele así.": "番紅花是我一分鐘前烤過的，所以才這麼香。",
            "Ahora viene la parte difícil: no hacer nada.": "現在是最難的部分：什麼都不做。",
            "Doce minutos, y mientras tanto les cuento lo del mercado.": "十二分鐘，趁這段時間我跟你們說說市場上的事。",
            "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.": "賣蝦的大叔已經認得我了，好的都幫我留著，我去晚了還會被他念。",
            "¿Escuchan eso? Ese ruidito es el socarrat.": "聽到了嗎？那個小小的聲音，就是鍋巴正在形成。"
        ]
    ]
}
#endif
