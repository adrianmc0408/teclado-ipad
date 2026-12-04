import Foundation

/// Emojis: los del panel por categorías, los recientes y los que se sugieren tras una palabra.
enum Emojis {
    /// Categorías del panel: símbolo de la pestaña y sus emojis.
    static let categorias: [(icono: String, emojis: [String])] = [
        ("face.smiling", lista("""
        😀😃😄😁😆😅🤣😂🙂🙃🫠😉😊😇🥰😍🤩😘😗☺️😚😙🥲😋😛😜🤪😝🤑🤗🤭🫢🫣🤫🤔🫡🤐🤨😐😑😶🫥😏😒🙄😬😮‍💨🤥😌😔😪🤤😴😷🤒🤕🤢🤮🤧🥵🥶🥴😵😵‍💫🤯🤠🥳🥸😎🤓🧐😕🫤😟🙁☹️😮😯😲😳🥺🥹😦😧😨😰😥😢😭😱😖😣😞😓😩😫🥱😤😡😠🤬😈👿💀☠️💩🤡👹👺👻👽👾🤖😺😸😹😻😼😽🙀😿😾🙈🙉🙊
        """)),
        ("hand.raised", lista("""
        👋🤚🖐️✋🖖🫱🫲🫳🫴👌🤌🤏✌️🤞🫰🤟🤘🤙👈👉👆🖕👇☝️🫵👍👎✊👊🤛🤜👏🙌🫶👐🤲🤝🙏✍️💅🤳💪🦾🦵🦶👂🦻👃🧠🫀🫁🦷🦴👀👁️👅👄🫦👶🧒👦👧🧑👱👨🧔👩🧓👴👵🙍🙎🙅🙆💁🙋🧏🙇🤦🤷👮🕵️💂🥷👷🤴👸👳👲🧕🤵👰🤰🤱👼🎅🤶🦸🦹🧙🧚🧛🧜🧝🧞🧟💆💇🚶🧍🧎🏃💃🕺👯🧖🧗🤺🏇⛷️🏂🏌️🏄🚣🏊⛹️🏋️🚴🚵🤸🤼🤽🤾🤹🧘🛀🛌👭👫👬💏💑👪
        """)),
        ("pawprint", lista("""
        🐶🐱🐭🐹🐰🦊🐻🐼🐻‍❄️🐨🐯🦁🐮🐷🐽🐸🐵🐔🐧🐦🐤🐣🐥🦆🦅🦉🦇🐺🐗🐴🦄🐝🪱🐛🦋🐌🐞🐜🪰🪲🪳🦟🦗🕷️🦂🐢🐍🦎🦖🦕🐙🦑🦐🦞🦀🐡🐠🐟🐬🐳🐋🦈🦭🐊🐅🐆🦓🦍🦧🦣🐘🦛🦏🐪🐫🦒🦘🦬🐃🐂🐄🐎🐖🐏🐑🦙🐐🦌🐕🐩🦮🐈🐓🦃🦚🦜🦢🦩🕊️🐇🦝🦨🦡🦫🦦🦥🐁🐀🐿️🦔🌵🎄🌲🌳🌴🪵🌱🌿☘️🍀🎍🪴🎋🍃🍂🍁🍄🐚🪨🌾💐🌷🌹🥀🌺🌸🌼🌻🌞🌝🌛🌜🌚🌕🌙🌎🌍🌏🪐💫⭐🌟✨⚡☄️💥🔥🌪️🌈☀️🌤️⛅☁️🌦️🌧️⛈️🌩️🌨️❄️☃️⛄🌬️💨💧💦☔🌊🌫️
        """)),
        ("fork.knife", lista("""
        🍏🍎🍐🍊🍋🍌🍉🍇🍓🫐🍈🍒🍑🥭🍍🥥🥝🍅🍆🥑🥦🥬🥒🌶️🫑🌽🥕🫒🧄🧅🥔🍠🥐🥯🍞🥖🥨🧀🥚🍳🧈🥞🧇🥓🥩🍗🍖🌭🍔🍟🍕🫓🥪🥙🧆🌮🌯🫔🥗🥘🫕🥫🍝🍜🍲🍛🍣🍱🥟🦪🍤🍙🍚🍘🍥🥠🥮🍢🍡🍧🍨🍦🥧🧁🍰🎂🍮🍭🍬🍫🍿🍩🍪🌰🥜🍯🥛🍼🫖☕🍵🧃🥤🧋🍶🍺🍻🥂🍷🥃🍸🍹🧉🍾🧊🥄🍴🍽️
        """)),
        ("soccerball", lista("""
        ⚽🏀🏈⚾🥎🎾🏐🏉🥏🎱🪀🏓🏸🏒🏑🥍🏏🪃🥅⛳🪁🏹🎣🤿🥊🥋🎽🛹🛼🛷⛸️🥌🎿🏆🥇🥈🥉🏅🎖️🏵️🎗️🎫🎟️🎪🎭🩰🎨🎬🎤🎧🎼🎹🥁🪘🎷🎺🪗🎸🪕🎻🎲♟️🎯🎳🎮🕹️🎰🧩🎉🎊🎈🎁🎀🪅🪩
        """)),
        ("car", lista("""
        🚗🚕🚙🚌🚎🏎️🚓🚑🚒🚐🛻🚚🚛🚜🛴🚲🛵🏍️🛺🚨🚔🚍🚘🚖🚡🚠🚟🚃🚋🚞🚝🚄🚅🚈🚂🚆🚇🚊🚉✈️🛫🛬🛩️💺🛰️🚀🛸🚁🛶⛵🚤🛥️🛳️⛴️🚢⚓⛽🚧🚦🚥🚏🗺️🗿🗽🗼🏰🏯🏟️🎡🎢🎠⛲⛱️🏖️🏝️🏜️🌋⛰️🏔️🗻🏕️⛺🏠🏡🏘️🏚️🏗️🏭🏢🏬🏣🏤🏥🏦🏨🏪🏫🏩💒🏛️⛪🕌🕍🛕🕋⛩️🌅🌄🌠🎇🎆🌇🌆🏙️🌃🌌🌉🌁
        """)),
        ("lightbulb", lista("""
        ⌚📱💻⌨️🖥️🖨️🖱️💾💿📷📸📹🎥📞☎️📺📻🎙️⏰⏳⌛📡🔋🔌💡🔦🕯️💸💵💶💰💳💎⚖️🧰🔧🔨🛠️⛏️🔩⚙️🧱⛓️🧲💣🧨🪓🔪🗡️⚔️🛡️🚬⚰️🏺🔮📿🧿💈⚗️🔭🔬🩹🩺💊💉🩸🧬🦠🧪🌡️🧹🧺🧻🚽🚿🛁🧼🪥🪒🧽🧴🛎️🔑🗝️🚪🪑🛋️🛏️🧸🖼️🪞🛍️🛒✉️📩📨📧💌📦🏷️📪📬📮📜📃📄📑🧾📊📈📉🗒️🗓️📆📅🗑️📋📁📂🗂️🗞️📰📓📔📒📕📗📘📙📚📖🔖🧷🔗📎🖇️📐📏🧮📌📍✂️🖊️🖋️✒️🖌️🖍️📝✏️🔍🔎🔏🔐🔒🔓
        """)),
        ("heart", lista("""
        ❤️🧡💛💚💙💜🖤🤍🤎💔❣️💕💞💓💗💖💘💝💟☮️✝️☪️🕉️☯️✡️🔯☦️♈♉♊♋♌♍♎♏♐♑♒♓⚛️☢️☣️📴📳🆚🅰️🅱️🆎🆑🅾️🆘❌⭕🛑⛔📛🚫💯💢♨️🚷🚯🚳🚱🔞📵🚭❗❕❓❔‼️⁉️🔅🔆〽️⚠️🚸🔱⚜️🔰♻️✅💹❇️✳️❎🌐💠Ⓜ️🌀💤🏧🚾♿🅿️🛂🛃🛄🛅🚹🚺🚼⚧️🚻🚮🎦📶🔣ℹ️🔤🔡🔠🆖🆗🆙🆒🆕🆓0️⃣1️⃣2️⃣3️⃣4️⃣5️⃣6️⃣7️⃣8️⃣9️⃣🔟🔢#️⃣*️⃣▶️⏸️⏯️⏹️⏺️⏭️⏮️⏩⏪⏫⏬◀️🔼🔽➡️⬅️⬆️⬇️↗️↘️↙️↖️↕️↔️↪️↩️⤴️⤵️🔀🔁🔂🔄🔃🎵🎶➕➖➗✖️♾️💲💱™️©️®️〰️➰➿🔚🔙🔛🔝🔜✔️☑️🔘🔴🟠🟡🟢🔵🟣⚫⚪🟤🔺🔻🔸🔹🔶🔷🔳🔲▪️▫️◾◽◼️◻️🟥🟧🟨🟩🟦🟪⬛⬜🟫🔈🔇🔉🔊🔔🔕📣📢💬💭🗯️♠️♣️♥️♦️🃏🎴🀄
        """)),
        ("flag", lista("""
        🏳️🏴🏁🚩🏳️‍🌈🏳️‍⚧️🇪🇸🇲🇽🇦🇷🇨🇴🇨🇱🇵🇪🇻🇪🇺🇾🇧🇴🇪🇨🇵🇾🇨🇺🇩🇴🇵🇷🇬🇹🇭🇳🇸🇻🇳🇮🇨🇷🇵🇦🇺🇸🇨🇦🇬🇧🇮🇪🇫🇷🇩🇪🇮🇹🇵🇹🇳🇱🇧🇪🇨🇭🇦🇹🇸🇪🇳🇴🇩🇰🇫🇮🇵🇱🇬🇷🇹🇷🇺🇦🇷🇺🇲🇦🇧🇷🇯🇵🇨🇳🇰🇷🇮🇳🇦🇺🇳🇿🇿🇦🇪🇺🇺🇳
        """)),
    ]

    private static func lista(_ s: String) -> [String] {
        s.filter { !$0.isWhitespace }.map { String($0) }
    }

    // MARK: recientes

    private static let recientesKey = "emojisRecientes"

    static var recientes: [String] { Store.defaults.stringArray(forKey: recientesKey) ?? [] }

    static func usado(_ e: String) {
        var r = recientes.filter { $0 != e }
        r.insert(e, at: 0)
        Store.defaults.set(Array(r.prefix(32)), forKey: recientesKey)
    }

    // MARK: sugerencia tras una palabra

    /// El emoji que va con una palabra («gracias» → 🙏), si hay uno claro.
    static func para(_ palabra: String) -> String? {
        let w = palabra.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        guard w.count >= 2 else { return nil }
        for r in ["jaja", "jeje", "jiji", "haha", "jsjs", "jajs", "xdd"] where w.hasPrefix(r) { return "😂" }
        if w == "xd" { return "😂" }
        return porPalabra[w]
    }

    /// Palabras plegadas (minúscula, sin tildes; ñ → n).
    private static let porPalabra: [String: String] = [
        // saludos y cortesía
        "hola": "👋", "holi": "👋", "holaa": "👋", "adios": "👋", "chao": "👋", "chau": "👋",
        "gracias": "🙏", "graciass": "🙏", "porfa": "🙏", "porfi": "🙏", "please": "🙏", "thanks": "🙏",
        "bravo": "👏", "aplausos": "👏", "ole": "👏",
        "vale": "👍", "genial": "👍", "okey": "👌", "ok": "👌", "perfecto": "👌", "perfecta": "👌",
        "guay": "😎", "cool": "😎", "crack": "😎", "top": "🔝",
        // cariño
        "amor": "❤️", "love": "❤️", "corazon": "❤️", "quiero": "❤️", "cari": "❤️", "carino": "❤️",
        "beso": "😘", "besos": "😘", "besito": "😘", "besitos": "😘", "besazo": "😘", "muak": "😘", "mua": "😘",
        "abrazo": "🤗", "abrazos": "🤗", "abrazote": "🤗",
        "guapo": "😍", "guapa": "😍", "precioso": "😍", "preciosa": "😍", "bonito": "😍", "bonita": "😍",
        "enamorado": "😍", "enamorada": "😍", "monada": "🥰", "mono": "🥰", "mona": "🥰",
        // estados de ánimo
        "feliz": "😊", "contento": "😊", "contenta": "😊", "happy": "😊", "alegria": "😊",
        "triste": "😢", "sad": "😢", "pena": "😢", "lloro": "😭", "llorar": "😭", "llorando": "😭",
        "enfadado": "😠", "enfadada": "😠", "cabreado": "😠", "cabreada": "😠", "rabia": "😠",
        "cansado": "😴", "cansada": "😴", "sueno": "😴", "dormir": "😴", "dormido": "😴", "dormida": "😴", "siesta": "😴",
        "miedo": "😱", "susto": "😱", "flipando": "🤯", "flipo": "🤯", "alucino": "🤯",
        "wow": "😮", "guau": "😮", "anda": "😮", "sorpresa": "😮",
        "uff": "😅", "ups": "😅", "uy": "😅", "vaya": "😅",
        "pienso": "🤔", "pensar": "🤔", "duda": "🤔", "hmm": "🤔", "mmm": "🤔",
        "lol": "😂", "risa": "😂", "risas": "😂", "gracioso": "😂", "graciosa": "😂",
        "ojo": "👀", "cotilleo": "👀", "salseo": "👀", "muerto": "💀", "muerta": "💀",
        "fuerza": "💪", "animo": "💪", "venga": "💪", "vamos": "💪", "suerte": "🍀",
        "enfermo": "🤒", "enferma": "🤒", "fiebre": "🤒", "asco": "🤢",
        // celebraciones
        "fiesta": "🎉", "party": "🎉", "felicidades": "🎉", "enhorabuena": "🎉", "celebrar": "🥳",
        "cumple": "🎂", "cumpleanos": "🎂", "tarta": "🎂", "regalo": "🎁", "regalos": "🎁",
        "navidad": "🎄", "reyes": "👑", "boda": "💍",
        // tiempo y lugares
        "fuego": "🔥", "fire": "🔥", "calor": "🥵", "frio": "🥶", "sol": "☀️", "lluvia": "🌧️", "llueve": "🌧️",
        "nieve": "❄️", "noche": "🌙", "playa": "🏖️", "piscina": "🏊", "vacaciones": "🌴", "viaje": "✈️",
        "avion": "✈️", "aeropuerto": "✈️", "coche": "🚗", "tren": "🚆", "casa": "🏠", "trabajo": "💼", "curro": "💼",
        "oficina": "💼", "reunion": "📅", "gimnasio": "🏋️", "gym": "🏋️", "correr": "🏃", "futbol": "⚽", "gol": "⚽",
        "musica": "🎵", "cancion": "🎶", "peli": "🎬", "cine": "🍿", "libro": "📖", "estudiar": "📚", "examen": "📝",
        "movil": "📱", "telefono": "📱", "llamo": "📞", "llamar": "📞", "llamada": "📞", "dinero": "💰", "pasta": "💰",
        "perro": "🐶", "gato": "🐱", "bebe": "👶", "flor": "🌸", "flores": "💐", "estrella": "⭐",
        // comida
        "comida": "🍽️", "comer": "🍽️", "cena": "🍽️", "cenar": "🍽️", "hambre": "🤤", "rico": "😋", "rica": "😋",
        "buenisimo": "😋", "buenisima": "😋", "delicioso": "😋", "pizza": "🍕", "hamburguesa": "🍔",
        "cerveza": "🍺", "cervecita": "🍺", "cervezas": "🍻", "birra": "🍺", "birras": "🍻", "vino": "🍷",
        "cafe": "☕", "cafelito": "☕", "coffee": "☕", "beer": "🍺", "paella": "🥘", "helado": "🍦",
    ]
}
