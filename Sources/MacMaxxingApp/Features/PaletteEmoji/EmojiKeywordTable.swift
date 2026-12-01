import Foundation

/// A compact, hand-written Turkish + English keyword table for the most used emoji.
/// One entry per line: `glyph | turkish keywords | english keywords`.
enum EmojiKeywordTable {
    struct Entry: Equatable {
        let glyph: String
        let turkish: [String]
        let english: [String]
    }

    static let entries: [Entry] = raw.split(separator: "\n").compactMap { line in
        let parts = line.split(separator: "|", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard parts.count == 3, !parts[0].isEmpty else { return nil }
        return Entry(glyph: parts[0],
                     turkish: parts[1].split(separator: " ").map(String.init),
                     english: parts[2].split(separator: " ").map(String.init))
    }

    // swiftlint:disable line_length
    private static let raw = """
    😀|gülen yüz mutlu sırıtma|grinning smile happy
    😃|gülen yüz mutlu sevinç|smiley happy joy
    😄|gülen gözler mutlu neşe|smile happy grin
    😁|sırıtma diş|beaming grin teeth
    😆|kahkaha gülme|laughing satisfied haha
    😅|terli gülme rahatlama|sweat smile relief
    🤣|yerde yuvarlanma kahkaha|rofl rolling laughing lol
    😂|sevinç gözyaşı kahkaha komik|joy tears laugh lol funny
    🙂|hafif gülümseme|slight smile
    🙃|ters yüz|upside down
    😉|göz kırpma|wink
    😊|gülümseme kızarma tatlı|blush smile
    😇|melek hale|innocent angel halo
    🥰|aşık kalpli yüz sevgi|love hearts adore in love
    😍|kalp gözlü aşık hayran|heart eyes love
    🤩|yıldız gözlü hayran|star struck wow
    😘|öpücük|kiss blowing
    😗|öpücük|kissing
    😚|öpücük kapalı gözler|kissing closed eyes
    😋|lezzetli nefis|yum delicious tasty
    😛|dil çıkarma|tongue
    😜|göz kırpma dil|wink tongue crazy
    🤪|çılgın deli|zany crazy wild
    😝|dil gözler kapalı|squinting tongue
    🤑|para yüz zengin|money mouth rich
    🤗|sarılma|hug hugging
    🤭|el ağız kıkırdama|giggle hand over mouth oops
    🤫|sus sessiz|shush quiet secret
    🤔|düşünme düşünen|thinking hmm
    🤐|fermuar ağız sır|zipper mouth secret
    🤨|şüpheli kaş|raised eyebrow skeptical
    😐|nötr ifadesiz|neutral
    😑|ifadesiz|expressionless
    😶|ağızsız sessiz|no mouth silent
    😏|sırıtma kendini beğenmiş|smirk
    😒|memnuniyetsiz sıkılmış|unamused
    🙄|göz devirme|eye roll
    😬|gerilmiş diş|grimace
    😮‍💨|nefes verme rahatlama|exhale sigh relief
    😌|rahatlamış huzur|relieved calm
    😔|düşünceli üzgün|pensive sad
    😪|uykulu|sleepy
    😴|uyku uyuyan|sleeping zzz
    😷|maske hasta|mask sick
    🤒|ateş hasta|fever sick thermometer
    🤕|yaralı sargı|injured bandage hurt
    🤢|bulantı mide|nauseated sick
    🤮|kusma|vomit
    🤧|hapşırma|sneeze
    🥵|sıcak|hot overheated
    🥶|soğuk donmuş|cold freezing
    🥴|sersem sarhoş|woozy drunk dizzy
    😵|baş dönmesi|dizzy knocked out
    🤯|patlayan kafa şok|mind blown exploding head
    🤠|kovboy|cowboy
    🥳|parti kutlama|party celebration
    😎|güneş gözlüğü havalı|cool sunglasses
    🤓|inek|nerd geek
    🧐|monokl inceleme|monocle curious
    😕|şaşkın|confused
    😟|endişeli|worried
    🙁|hafif üzgün|slightly frowning
    ☹️|üzgün|frowning sad
    😮|şaşkın ağız açık|open mouth surprised
    😯|sessiz şaşkın|hushed
    😲|şaşırmış|astonished
    😳|kızarmış utanmış|flushed embarrassed
    🥺|yalvaran gözler|pleading puppy eyes
    😦|somurtma|frowning open mouth
    😧|acı|anguished
    😨|korkmuş|fearful scared
    😰|soğuk ter endişe|anxious sweat
    😥|üzgün rahatlamış|sad relieved
    😢|ağlama gözyaşı|cry tear sad
    😭|hüngür hüngür ağlama|sob crying loud
    😱|çığlık korku|scream fear
    😖|şaşkın sıkıntı|confounded
    😣|azimli|persevering
    😞|hayal kırıklığı|disappointed
    😓|soğuk ter|downcast sweat
    😩|bitkin yorgun|weary tired
    😫|yorgun|tired
    🥱|esneme sıkılmış|yawn bored
    😤|burun buharı öfke|triumph huffing
    😡|kızgın öfke|angry rage
    😠|kızgın|angry mad
    🤬|küfür sinirli|cursing swearing
    😈|şeytan gülümseme|smiling devil
    👿|kızgın şeytan|angry devil imp
    💀|kafatası ölüm|skull dead
    ☠️|kurukafa tehlike|skull crossbones danger
    💩|kaka|poop poo
    🤡|palyaço|clown
    👻|hayalet|ghost
    👽|uzaylı|alien
    🤖|robot|robot
    🎃|balkabağı cadılar bayramı|pumpkin halloween
    😺|gülen kedi|grinning cat
    😸|mutlu kedi|grinning cat smiling eyes
    😻|aşık kedi|heart eyes cat
    🙈|görmeyen maymun|see no evil monkey
    🙉|duymayan maymun|hear no evil monkey
    🙊|konuşmayan maymun|speak no evil monkey
    💋|öpücük izi dudak|kiss mark lips
    💌|aşk mektubu|love letter
    ❤️|kalp aşk sevgi kırmızı|red heart love
    🧡|turuncu kalp|orange heart
    💛|sarı kalp|yellow heart
    💚|yeşil kalp|green heart
    💙|mavi kalp|blue heart
    💜|mor kalp|purple heart
    🖤|siyah kalp|black heart
    🤍|beyaz kalp|white heart
    🤎|kahverengi kalp|brown heart
    💔|kırık kalp|broken heart
    ❣️|kalp ünlem|heart exclamation
    💕|iki kalp|two hearts
    💞|dönen kalpler|revolving hearts
    💓|atan kalp|beating heart
    💗|büyüyen kalp|growing heart
    💖|parlayan kalp|sparkling heart
    💘|okla kalp|heart arrow cupid
    💝|kurdeleli kalp hediye|heart ribbon gift
    💯|yüz puan|hundred perfect
    💢|öfke işareti|anger symbol
    💥|patlama çarpışma|collision boom
    💫|baş dönmesi yıldız|dizzy star
    💦|ter damlaları su|sweat droplets water
    💨|koşma rüzgar|dash wind
    🕳️|delik|hole
    💬|konuşma balonu|speech bubble chat
    💭|düşünce balonu|thought bubble
    💤|uyku|zzz sleep
    👋|el sallama merhaba|waving hand hello
    🤚|el kaldırma|raised back of hand
    🖐️|açık el|hand splayed
    ✋|dur el|raised hand stop
    👌|tamam el|ok hand
    🤌|parmaklar toplanmış|pinched fingers
    ✌️|zafer barış|victory peace
    🤞|parmak çaprazlama şans|crossed fingers luck
    🤟|seni seviyorum|love you gesture
    🤘|rock boynuz|rock horns
    🤙|beni ara|call me
    👈|sola işaret|point left
    👉|sağa işaret|point right
    👆|yukarı işaret|point up
    👇|aşağı işaret|point down
    ☝️|yukarı parmak|index pointing up
    👍|başparmak beğen olumlu|thumbs up like yes
    👎|başparmak aşağı olumsuz|thumbs down dislike no
    ✊|yumruk|raised fist
    👊|yumruk vuruş|fist bump punch
    👏|alkış|clap applause
    🙌|eller havada kutlama|raising hands celebration hooray
    👐|açık eller|open hands
    🤲|avuç içi|palms up
    🤝|el sıkışma anlaşma|handshake deal
    🙏|dua teşekkür rica|pray thanks please folded hands
    ✍️|yazan el|writing hand
    💅|oje|nail polish
    🤳|özçekim|selfie
    💪|kas güç|muscle strong flex
    🦾|mekanik kol|mechanical arm
    🧠|beyin|brain
    👀|gözler bakış|eyes look
    👁️|göz|eye
    👅|dil|tongue
    👄|ağız dudak|mouth lips
    👶|bebek|baby
    🧒|çocuk|child
    👦|erkek çocuk|boy
    👧|kız çocuk|girl
    🧑|kişi|person
    👨|erkek adam|man
    👩|kadın|woman
    🧓|yaşlı kişi|older person
    👴|dede yaşlı adam|old man
    👵|nine yaşlı kadın|old woman
    🙋|el kaldıran|raising hand
    🤦|yüz kapama|facepalm
    🤷|omuz silkme|shrug
    💁|bilgi veren|information desk
    🙅|hayır işareti|no gesture
    🙆|tamam işareti|ok gesture
    🙇|eğilme saygı|bow
    👮|polis|police officer
    👷|inşaat işçisi|construction worker
    🕵️|dedektif|detective
    💂|muhafız|guard
    🧑‍💻|yazılımcı bilgisayar|technologist developer coder
    🧑‍🍳|aşçı|cook chef
    🧑‍🎓|öğrenci mezun|student graduate
    🧑‍🏫|öğretmen|teacher
    🧑‍⚕️|doktor sağlık|health worker doctor
    🧑‍🚀|astronot|astronaut
    🧑‍🎨|sanatçı|artist
    🦸|süper kahraman|superhero
    🧙|büyücü|mage wizard
    🧛|vampir|vampire
    🧟|zombi|zombie
    🧜|deniz kızı|merperson mermaid
    🧚|peri|fairy
    👼|bebek melek|baby angel
    🎅|noel baba|santa claus
    💃|dans eden kadın|dancer dancing
    🕺|dans eden adam|man dancing
    🚶|yürüyen|walking
    🏃|koşan|running
    👪|aile|family
    👣|ayak izi|footprints
    🐶|köpek yüz|dog face
    🐱|kedi yüz|cat face
    🐭|fare|mouse
    🐹|hamster|hamster
    🐰|tavşan|rabbit
    🦊|tilki|fox
    🐻|ayı|bear
    🐼|panda|panda
    🐨|koala|koala
    🐯|kaplan|tiger
    🦁|aslan|lion
    🐮|inek|cow
    🐷|domuz|pig
    🐸|kurbağa|frog
    🐵|maymun|monkey
    🐔|tavuk|chicken
    🐧|penguen|penguin
    🐦|kuş|bird
    🐤|civciv|chick
    🦆|ördek|duck
    🦅|kartal|eagle
    🦉|baykuş|owl
    🦇|yarasa|bat
    🐺|kurt|wolf
    🐗|yaban domuzu|boar
    🐴|at|horse
    🦄|tek boynuzlu at unicorn|unicorn
    🐝|arı|bee
    🐛|tırtıl böcek|bug caterpillar
    🦋|kelebek|butterfly
    🐌|salyangoz|snail
    🐞|uğur böceği|lady beetle ladybug
    🐜|karınca|ant
    🕷️|örümcek|spider
    🐢|kaplumbağa|turtle
    🐍|yılan|snake
    🦎|kertenkele|lizard
    🐙|ahtapot|octopus
    🦑|kalamar|squid
    🦀|yengeç|crab
    🐠|balık tropikal|tropical fish
    🐟|balık|fish
    🐬|yunus|dolphin
    🐳|balina|whale
    🦈|köpek balığı|shark
    🐊|timsah|crocodile
    🐘|fil|elephant
    🦒|zürafa|giraffe
    🐪|deve|camel
    🐑|koyun|sheep
    🐐|keçi|goat
    🐕|köpek|dog
    🐈|kedi|cat
    🐓|horoz|rooster
    🦃|hindi|turkey
    🕊️|güvercin barış|dove peace
    🐇|tavşan|rabbit
    🐿️|sincap|chipmunk squirrel
    🌵|kaktüs|cactus
    🎄|yılbaşı ağacı|christmas tree
    🌲|çam ağacı|evergreen tree
    🌳|ağaç|tree
    🌴|palmiye|palm tree
    🌱|fide filiz|seedling sprout
    🌿|ot yaprak|herb leaf
    🍀|dört yapraklı yonca şans|four leaf clover luck
    🍁|akçaağaç yaprağı sonbahar|maple leaf autumn
    🍂|düşen yaprak|fallen leaf
    🌷|lale|tulip
    🌹|gül|rose
    🌻|ayçiçeği|sunflower
    🌼|çiçek|blossom flower
    🌸|kiraz çiçeği|cherry blossom
    💐|buket çiçek|bouquet
    🍄|mantar|mushroom
    🌍|dünya avrupa afrika|globe europe africa world earth
    🌎|dünya amerika|globe americas
    🌏|dünya asya|globe asia
    🌙|ay hilal|crescent moon
    🌕|dolunay|full moon
    ⭐|yıldız|star
    🌟|parlayan yıldız|glowing star
    ✨|parıltı kıvılcım|sparkles
    ⚡|şimşek yıldırım|lightning high voltage
    🔥|ateş alev|fire flame hot
    🌈|gökkuşağı|rainbow
    ☀️|güneş|sun
    ⛅|parçalı bulutlu|sun behind cloud
    ☁️|bulut|cloud
    🌧️|yağmur|rain cloud
    ⛈️|fırtına|storm thunder
    ❄️|kar tanesi|snowflake
    ⛄|kardan adam|snowman
    💧|damla su|droplet water
    🌊|dalga deniz|wave sea ocean
    🍎|kırmızı elma|red apple
    🍏|yeşil elma|green apple
    🍐|armut|pear
    🍊|portakal mandalina|orange tangerine
    🍋|limon|lemon
    🍌|muz|banana
    🍉|karpuz|watermelon
    🍇|üzüm|grapes
    🍓|çilek|strawberry
    🍒|kiraz|cherries
    🍑|şeftali|peach
    🥭|mango|mango
    🍍|ananas|pineapple
    🥥|hindistan cevizi|coconut
    🥝|kivi|kiwi
    🍅|domates|tomato
    🥑|avokado|avocado
    🥕|havuç|carrot
    🌽|mısır|corn
    🌶️|acı biber|hot pepper chili
    🥔|patates|potato
    🍞|ekmek|bread
    🥐|kruvasan|croissant
    🧀|peynir|cheese
    🍳|yumurta tavada|cooking egg fried
    🥞|krep pankek|pancakes
    🥓|pastırma|bacon
    🍔|hamburger|hamburger burger
    🍟|patates kızartması|french fries
    🍕|pizza|pizza
    🌭|sosisli|hot dog
    🌮|taco|taco
    🌯|dürüm|burrito wrap
    🥙|pide dürüm|stuffed flatbread
    🍝|makarna spagetti|spaghetti pasta
    🍜|noodle çorba|ramen noodles
    🍣|suşi|sushi
    🍤|karides|fried shrimp
    🍦|dondurma|ice cream
    🍩|çörek donut|doughnut
    🍪|kurabiye|cookie
    🎂|doğum günü pastası|birthday cake
    🍰|pasta dilim|cake shortcake
    🍫|çikolata|chocolate
    🍬|şeker|candy
    🍿|patlamış mısır|popcorn
    ☕|kahve çay sıcak içecek|coffee tea hot beverage
    🍵|çay|tea
    🍺|bira|beer
    🍻|bira kadeh tokuşturma|beers cheers
    🍷|şarap|wine
    🥂|kadeh kutlama şerefe|champagne cheers toast
    🍹|kokteyl|tropical drink cocktail
    🥤|bardak içecek|cup with straw
    ⚽|futbol topu|soccer ball football
    🏀|basketbol|basketball
    🏈|amerikan futbolu|american football
    ⚾|beyzbol|baseball
    🎾|tenis|tennis
    🏐|voleybol|volleyball
    🎱|bilardo|pool billiards
    🏓|masa tenisi|ping pong
    🥊|boks eldiveni|boxing glove
    🏆|kupa ödül şampiyon|trophy award winner
    🥇|birincilik altın madalya|gold medal first
    🎯|hedef tam isabet|bullseye target
    🎮|oyun kumandası|video game controller
    🎲|zar|dice
    🧩|yapboz|puzzle
    🎨|palet sanat|art palette
    🎬|film klaket|clapper board movie
    🎤|mikrofon|microphone
    🎧|kulaklık|headphone
    🎸|gitar|guitar
    🎹|piyano klavye|piano keyboard
    🥁|davul|drum
    🎵|nota müzik|musical note
    🎶|notalar müzik|musical notes
    🚗|araba otomobil|car automobile
    🚕|taksi|taxi
    🚌|otobüs|bus
    🏎️|yarış arabası|racing car
    🚓|polis arabası|police car
    🚑|ambulans|ambulance
    🚒|itfaiye|fire engine
    🚲|bisiklet|bicycle bike
    🛵|moped scooter|motor scooter
    🏍️|motosiklet|motorcycle
    🚂|lokomotif tren|locomotive train
    🚇|metro|metro subway
    ✈️|uçak|airplane
    🚀|roket|rocket
    🛸|uçan daire|flying saucer ufo
    ⛵|yelkenli|sailboat
    🚢|gemi|ship
    ⚓|çapa|anchor
    🏠|ev|house home
    🏢|ofis binası|office building
    🏥|hastane|hospital
    🏫|okul|school
    🕌|cami|mosque
    ⛪|kilise|church
    🗽|özgürlük heykeli|statue of liberty
    🗼|kule tokyo|tokyo tower
    🏰|kale|castle
    ⛰️|dağ|mountain
    🏖️|plaj sahil|beach
    🏝️|ada|island
    ⌚|saat kol saati|watch
    📱|telefon cep|mobile phone
    💻|dizüstü bilgisayar|laptop computer
    🖥️|masaüstü bilgisayar|desktop computer
    ⌨️|klavye|keyboard
    🖱️|fare|computer mouse
    💾|disket kaydet|floppy disk save
    💿|cd disk|optical disk cd
    📷|kamera fotoğraf|camera photo
    📹|video kamera|video camera
    📺|televizyon|television tv
    📻|radyo|radio
    🔋|pil batarya|battery
    🔌|fiş priz|electric plug
    💡|ampul fikir|light bulb idea
    🔦|el feneri|flashlight
    📚|kitaplar|books
    📖|açık kitap|open book
    📝|not kalem not defteri|memo note pencil
    ✏️|kalem|pencil
    🖊️|tükenmez kalem|pen
    📌|raptiye iğne|pushpin pin
    📎|ataç|paperclip
    ✂️|makas|scissors
    📁|klasör|file folder
    📂|açık klasör|open folder
    📅|takvim|calendar
    📆|takvim sayfa|tear off calendar
    📈|artan grafik|chart increasing
    📉|azalan grafik|chart decreasing
    📊|çubuk grafik|bar chart
    📋|pano panoya kopyala|clipboard
    📧|e-posta|email mail
    📨|gelen posta|incoming envelope
    📦|paket kutu|package box
    📮|posta kutusu|postbox
    🔒|kilit kilitli|locked lock
    🔓|kilit açık|unlocked
    🔑|anahtar|key
    🔨|çekiç|hammer
    🔧|anahtar alet|wrench tool
    ⚙️|dişli ayar|gear settings
    🧰|alet kutusu|toolbox
    🔗|bağlantı link|link chain
    🔍|büyüteç ara|magnifying glass search
    🔔|zil bildirim|bell notification
    🔕|sessiz zil|bell off mute
    💰|para çuvalı|money bag
    💵|dolar banknot|dollar banknote
    💳|kredi kartı|credit card
    💎|elmas mücevher|gem diamond
    🎁|hediye|gift present
    🎈|balon|balloon
    🎉|parti konfeti kutlama|party popper confetti celebration
    🎊|konfeti|confetti ball
    🎀|kurdele fiyonk|ribbon bow
    🧸|oyuncak ayı|teddy bear
    ✅|onay işareti tamam|check mark done
    ✔️|onay|check mark
    ❌|çarpı iptal|cross mark cancel
    ❎|çarpı düğmesi|cross mark button
    ❓|soru işareti|question mark
    ❗|ünlem|exclamation mark
    ⚠️|uyarı dikkat|warning caution
    🚫|yasak|prohibited forbidden
    ⛔|giriş yok|no entry
    ➕|artı ekle|plus add
    ➖|eksi|minus
    ➡️|sağ ok|right arrow
    ⬅️|sol ok|left arrow
    ⬆️|yukarı ok|up arrow
    ⬇️|aşağı ok|down arrow
    🔄|yenile döngü|counterclockwise arrows refresh
    🔁|tekrar|repeat
    ▶️|oynat|play
    ⏸️|duraklat|pause
    ⏹️|durdur|stop
    ⏩|ileri sar|fast forward
    ⏪|geri sar|rewind
    🔴|kırmızı daire|red circle
    🟠|turuncu daire|orange circle
    🟡|sarı daire|yellow circle
    🟢|yeşil daire|green circle
    🔵|mavi daire|blue circle
    🟣|mor daire|purple circle
    ⚫|siyah daire|black circle
    ⚪|beyaz daire|white circle
    🟥|kırmızı kare|red square
    🟩|yeşil kare|green square
    🟦|mavi kare|blue square
    ♻️|geri dönüşüm|recycling recycle
    ©️|telif hakkı|copyright
    ®️|tescilli|registered
    ™️|marka|trade mark
    #️⃣|diyez|keycap hash
    🇹🇷|türkiye bayrak|turkey flag
    🇺🇸|amerika abd bayrak|united states flag usa
    🇬🇧|ingiltere birleşik krallık bayrak|united kingdom flag uk
    🇩🇪|almanya bayrak|germany flag
    🇫🇷|fransa bayrak|france flag
    🇪🇸|ispanya bayrak|spain flag
    🇮🇹|italya bayrak|italy flag
    🇯🇵|japonya bayrak|japan flag
    🇪🇺|avrupa birliği bayrak|european union flag
    🏳️‍🌈|gökkuşağı bayrağı|rainbow flag pride
    🏁|bitiş bayrağı|chequered flag finish
    🚩|bayrak işaret|triangular flag
    """
    // swiftlint:enable line_length
}
