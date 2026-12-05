# Teclado Dividido para iPad: resumen para continuar

> Estado a 4 de diciembre de 2026. Este fichero está pensado para retomar el proyecto en
> otra conversación con Claude (o en otro ordenador) sin perder contexto.

## Qué es

App de teclado para el **iPad Pro M5 de 11"** de Adrián (iPadOS 26/27). Ese modelo no tiene
teclado dividido de serie, y la idea es tener **una copia del teclado de Apple** con modo dividido.
Se desarrolla **sin Mac**: el código se escribe en Windows y se compila en GitHub Actions.

- Repo público: https://github.com/adrianmc0408/teclado-ipad
- Cada push a `main` compila en GitHub Actions (macOS, gratis por ser público) y publica una
  **IPA sin firmar** en Releases (`v1.0.N`).
- Se instala con **atvloadly** (servidor Linux de Adrián, Apple ID gratuita, renueva sola cada 7 días).
  También vale Sideloadly. No hay cuenta de Apple Developer de pago.
- Después: Ajustes › General › Teclado › Teclados › Añadir › «Teclado Dividido», y activar
  «Permitir acceso total» (sonido, vibración).

## Estructura

| Ruta | Qué hay |
|---|---|
| `project.yml` | Proyecto XcodeGen: app `TecladoDividido` + extensión `TecladoKeyboard` (iOS 17+, solo iPad, Swift 5) |
| `App/` | App contenedora (SwiftUI): instrucciones, gestos, campo de prueba e icono (`Assets.xcassets`) |
| `Keyboard/KeyboardViewController.swift` | Lógica de texto: insertar, autocorrección y deshacer, doble espacio = punto, mayúsculas automáticas, claro/oscuro, alto del teclado |
| `Keyboard/KeyboardView.swift` | Colocación de teclas, toques, zonas dinámicas, deslizar (flicks), acentos, trackpad, gestos de dos dedos, animación dividir/juntar, medidas |
| `Keyboard/KeyCapView.swift` | Dibujo de cada tecla y colores (dinámicos claro/oscuro), ventana de acentos |
| `Keyboard/Layout.swift` | Distribuciones (completo y dividido; letras, .?123, #+=), carácter al deslizar, acentos |
| `Keyboard/TextEngine.swift` | Sugerencias, autocorrección, probabilidad de cada letra, aprendizaje del usuario |
| `Keyboard/NeuralLM.swift` | Inferencia del modelo de idioma (int8 mapeado del fichero, Accelerate) |
| `Keyboard/Lexicon.swift`, `Tokenizer.swift`, `TouchModel.swift` | Vocabulario, tokenizador (idéntico al de Python) y desvío aprendido del dedo en cada tecla |
| `Keyboard/SuggestionBar.swift` | Barra de sugerencias: tres huecos, botón de emojis, pulsación larga para olvidar |
| `Keyboard/Emojis.swift`, `EmojiPanel.swift`, `Resources/emojis.tsv` | Lista completa de emojis con tonos, recientes, emoji sugerido tras una palabra y el panel |
| `Shared/` | Lo que comparten app y teclado: `Store` (App Group), `Backup` (copia), `Ajustes` |
| `Keyboard/Resources/` | `modelo_es.bin` y `vocab_es.tsv` (el modelo que lleva la app) |
| `modelo/` | Entrenamiento en Python/PyTorch (ver abajo) |
| `.github/workflows/compilar.yml` | XcodeGen → xcodebuild sin firmar → comprueba que la app no está vacía → IPA → Release |

## Funciones hechas

- Aspecto de **iPadOS 26** medido en capturas reales del teclado de Apple (iPad Pro 11"):
  - vertical: tecla 57,5 × 55,5 pt, huecos 10/9, márgenes 9, radio 10;
  - horizontal: 83,5 × 74 pt, huecos 14/12, márgenes 15, radio 12;
  - fila 1 = tab + 10 letras + borrar (12,3 anchos de tecla).
  - Todas las teclas del mismo color y sin sombra: oscuro #434343 con símbolo gris #7B7B7B; claro blanco con gris #949597.
  - Símbolo gris al 26 % del alto y letra al 69 % (completo: 66,7 %). Medido en capturas del teclado completo
    de iPadOS 26 (tecla de 73,5 pt): letra de 0,343 del alto de la tecla (mayúscula de 18 pt), «.?123» y demás
    etiquetas de 0,253, sugerencias de 17 pt. En el dividido (Apple no tiene en este iPad) siguen 0,40 y 0,30. Iconos de las teclas especiales abajo a la izquierda o a la derecha.
- **Dividido** con las proporciones del dividido clásico de Apple: tecla 55 pt en vertical y 57 pt en horizontal, alto = 1,06 × ancho; incluye **teclas fantasma** en el borde del hueco.
- **Dividir/juntar con dos dedos** siguiendo los dedos. Cada tecla se interpola entre los dos modos, la barra espaciadora se parte en dos y el alto del teclado cambia a la vez. Los fondos de las teclas de la animación van opacos en una capa común (`Morph.bgHost`) con la transparencia de la tecla puesta a la capa entera: en oscuro las teclas son translúcidas y, si no, donde dos se cruzan se veía una zona más clara. Las etiquetas de una tecla que pasa por encima de otra se desvanecen mientras se cruzan. Al soltar, muelle hacia el otro modo si se ha recorrido el 40 % del camino o los dedos iban rápido hacia él (si no, vuelve). Si un pulgar empieza en la barra espaciadora y otro dedo bajó a la vez, la barra espera 70 pt antes de hacerse trackpad, para no robarle el gesto al pellizco. Mientras iPadOS no da el alto pedido (tarda; al juntar el completo es más alto), `computeLayout` aplasta las filas para caber en vez de cortarlas, y el gesto recalcula sus posiciones al cambiar el alto (`refreshMorphTargets`): con un gesto rápido el teclado parecía quedarse «pensando» un segundo. La tecla que ocupa el sitio del micrófono hace lo mismo.
- **Deslizar hacia abajo** en una tecla escribe el carácter gris (números y símbolos), como en el iPad. Hace falta medio alto de fila hacia abajo y que sea claramente vertical (1,5 veces más que en horizontal); una vez activado se mantiene hasta 0,35. Antes bastaba 0,32 y al escribir rápido salían números sin querer.
- Barra espaciadora o **dos dedos como trackpad**, solo en horizontal y multitáctil (con el trackpad puesto, cualquier otro dedo también mueve el cursor y no se acaba hasta levantar el último: se puede mantener uno en la barra y deslizar con otro, o ir alternando dedos), con aceleración como un ratón (`trackpadGain`, curva continua: 14 pt por letra con el dedo parado, 9 a 200 pt/s, 5,4 a 500, 3 a 1000, 2 desde ~1500; velocidad suavizada en el tiempo, 80 ms, con todas las muestras del dedo — `coalescedTouches` — y su posición precisa; la primera versión, por escalones y suavizada por evento, daba tirones). **Inercia** como el scroll de iOS: al soltar rápido (más de 450 pt/s, medida en los últimos ~80 ms; si el dedo se paró antes, no hay) el cursor sigue un dedo virtual que frena ×0,996 por ms (iOS: 0,998 en listas) pasando por la misma curva, así que acaba fino; tocar lo para y sigue el trackpad desde ahí. Mientras dura, las teclas pierden las letras y quedan casi transparentes como en el de Apple (`keyBgTrackpad`: blanco 52 % en claro, 10 % en oscuro; la barra no se queda marcada; sugerencias al 40 %). **Sin movimiento vertical (decidido, 5 dic 2026)**: el de Apple mueve el cursor como un ratón porque el teclado del sistema le pide al campo «cursor en este punto» (`beginFloatingCursor`); un teclado de terceros solo ve el texto y mueve «N letras», y no puede saber dónde corta el campo las líneas (investigado: no hay API ni truco). Se probó maquetando el párrafo con TextKit y un ancho estimado (como legitminh/vietmoi#8 y anomalyco/hex#2192, commit 9f5ff20): cada app tiene un ancho distinto y caía desviado; Adrián prefirió quitarlo. **acentos** con pulsación larga, bloqueo de mayúsculas, tabulador, borrado acelerado (después borra palabras enteras).
- **Autocorrección**: usa el corrector del sistema (`UITextChecker`), la distancia a las teclas donde tocaste y el modelo de idioma. Se deshace pulsando borrar justo después. Como en Android (LatinIME `revertCommit`), deshacer una vez solo respeta esa vez y le quita un punto a la palabra corregida en el diccionario del usuario; deshacer la misma palabra otra vez antes de 30 días (`deshechas2`, con la fecha) la aprende y ya no se corrige (`rechazadas`). Elegir tu palabra entre comillas en la barra la aprende a la primera. El rechazo solo se apunta si después de deshacer te quedas con tu palabra (espacio, punto o intro sin tocar nada más: `pendingReject`); si sigues borrando para quitarla no cuenta, y esa vez tampoco se vuelve a corregir. Hasta la 1.0.26 bastaba un deshacer: `forgetOldRejections` limpia una vez lo que quedó marcado.
- **Campos sin corrección**: en direcciones web, correos, usuarios, contraseñas y códigos (`keyboardType` .URL/.emailAddress, `textContentType`, `isSecureTextEntry`) o si la app pone `autocorrectionType = .no`, no hay corrección, sugerencias, tildes, doble espacio = punto ni aprendizaje de palabras (`plainField`). En un campo normal, la palabra que parece una dirección (`://`, `@`, `www.`, «google.com») tampoco se corrige (`typingAddress`). Las zonas dinámicas siguen siempre activas, y los toques enseñan al modelo de toque salvo en contraseñas. En esos campos la barra de sugerencias se quita y el teclado queda 44 pt más bajo (`barVisible`; solo por el tipo de campo, no por `typingAddress`, para que no dé saltos al escribir).
- **Teclas según el campo** (`FieldKind`, `Layouts.fieldKeys`): junto a la barra espaciadora, solo en letras: «/» (deslizar «:») y «.com» (deslizar «.es»; mantener: .es .net .org .eu .dev) en direcciones y en la barra de Safari (`.URL`, `.webSearch`); «@» y «.» en correos; «@» y «#» en `.twitter`. En el dividido va una en cada mitad, por fuera de los espacios. Son de contacto directo (`KeyDef.bottom`): no entran en las zonas dinámicas ni roban toques a las letras. La capa de números en campos numéricos se elige al cambiar de tipo de campo, también al pasar de un campo a otro sin cerrar el teclado.
- **Vocabulario tuyo**: las palabras que no están en el vocabulario del modelo pero has escrito 2 veces o más («Wiloc», «jajaj») salen en la barra al empezar a escribirlas (`personalCandidates`, peso 0,002 × usos, máx. 0,05), con la mayúscula con que las escribes si nunca las has puesto en minúscula (`UserLexicon.form`, clave `formasUsuario`). Del iPad se lee lo único que iPadOS deja a un teclado (`requestSupplementaryLexicon`): nombres y apellidos de los contactos (no se corrigen, se ofrecen en la barra y «garcia» → «García» si no están en el vocabulario) y las sustituciones de texto de Ajustes («qtal» → «¿Qué tal?» al terminar la palabra, se deshace borrando). Lo que aprendió el teclado de Apple no se puede leer.
- **Parejas tuyas** (`UserLexicon.pairs`, clave `parejasUsuario`, hasta 30.000): qué escribes detrás de cada palabra. Con 2 o más veces, pesa en la palabra siguiente, en el autocompletado y en las zonas dinámicas: P = (1 − λ)·modelo + λ·tuya, con λ = 0,4·n/(n+5) (n = veces que has escrito algo detrás de esa palabra).
- **Datos compartidos y copia de seguridad** (`Shared/Store.swift`, `Shared/Backup.swift`, la sección de la app). Prueba de App Group: la IPA va firmada en provisional (`codesign -s -` en el flujo de GitHub) con `Firma/*.entitlements` pidiendo `group.com.adrianmc0408.tecladodividido`; Sideloadly/atvloadly vuelven a firmar con la cuenta y pueden renombrar el grupo o no darlo (con Apple ID gratuito hay informes de las dos cosas, y de extensiones que no arrancan). `Store` busca los grupos que funcionen (ALTAppGroups del Info.plist, los del `embedded.mobileprovision`, el original) y usa el más corto de los nuestros: con Sideloadly (Apple ID gratuito, probado en la 1.0.39) la app recibe `…tecladodividido.EQUIPO` y el teclado ese mismo más `…tecladodividido.EQUIPO.keyboard.EQUIPO` y si no hay ninguno usa los ajustes propios como antes; la primera vez con grupo copia lo que había (`migradoAlGrupo`). El teclado apunta su grupo en `grupoTeclado` al aparecer; la app solo usa la copia automática si lo ve (había un diagnóstico en la app, quitado tras confirmar que funciona; está en el historial de git, commit «Diagnóstico de datos compartidos…»).
  - Con grupo: la app hace la copia sola (carpeta elegida una vez con marcador de seguridad, mejor en iCloud Drive; una copia al día al abrir la app, `teclado-copia.json`) y restaura escribiendo en el almacén; el teclado ve `copiaRestaurada` cambiada al aparecer y vuelve a leerlo todo.
  - Sin grupo: por el portapapeles como antes: la app pone en un campo «⌨︎ Copia del teclado» o «⌨︎ Restaurar copia» y la barra del teclado ofrece copiar o restaurar (necesita acceso total).
  - Si la versión con App Group impide arrancar el teclado: reinstalar la anterior (v1.0.37) y quitar el paso de `codesign` del flujo.
  - **Tildes, eñes y apóstrofos** (`accentFix`): si Apple dice que la forma escrita no existe («mio», «tambien», «dont») se pone siempre; si existen las dos, hace falta que la forma con tilde sea 3 veces más probable en la frase (10 y con contexto en pares como esta/está, que/qué). Nunca pone «sólo», «éste»…
  - **Tilde en la palabra anterior** (`previousAccentFix` + `checkPreviousWord`): al terminar una palabra se compara P(variante | antes) · P(esta palabra | antes, variante) con lo mismo sin tilde; si es 5 veces más probable, se cambia la anterior («que tal» → «qué tal»). Se calcula en el hilo del modelo y solo se aplica si no has escrito nada mientras tanto; borrar justo después lo deshace (y ahí no se vuelve a poner). Medido con `modelo/probar_tildes.py` (2.500 casos de frases con tildes): arregla el 79 % de las tildes que faltan en pares ambiguos (solo con lo anterior, el 62 %) y estropea el 0,43 % de las que iban sin tilde (antes el 0,34 %).
  - **Errata en la palabra anterior** (mismo camino): si la anterior es una palabra que existe pero hay otra a una tecla vecina de distancia (`typoVariants`, misma fila o la de al lado) que con la palabra siguiente es 50 veces más probable, se cambia («la cada es» → «casa»). Solo en español. Medido con `modelo/probar_erratas.py` (v6, 3.000 frases de chat): arregla el 94 % de estas erratas, cambia a otra equivocada el 2,6 % y estropea el 0,07 % de las palabras buenas que tienen una vecina que existe (con ×10: 0,29 %). Las candidatas que ni con P(siguiente) = 1 llegarían no se calculan.
  - **y → e, o → u** (`conjunctionRule`): «padres e hijos», «Juan e Isabel», «siete u ocho», «uno u otro»; no delante de hie/hia («agua y hielo») ni con la «y» que abre frase («¿Y Isabel?»).
  - **Reglas fijas para saludos y preguntas** (van antes que el modelo, solo en español): el corpus casi no tiene charla y en él «hola que» sale 5 veces más que «hola qué», así que el modelo no pone esas tildes ni mirando la palabra siguiente (probado en la 1.0.27). `greetingRule`: «que tal» al empezar frase o tras un saludo (con nombre o coma: «hola juan, que tal») → «qué tal»; «como» + estás/vas/andas… tras un saludo → «cómo». `estasRule`: «estas/esta» tras «qué tal», «cómo», «dónde» → «estás/está». `questionFix` (al escribir «?»): la palabra que abre la pregunta (tras un saludo y un nombre) lleva tilde: «que haces?» → «qué haces?», «por que no vienes?» → «por qué»; no en «que si…?». Fallará en raros como «Cuando llegues me avisas?»; borrar justo después lo deshace.
  - **Nombres propios** (`nameFix`): «garcia» → «García», «adrian» → «Adrián» (tilde si la forma con tilde es 1,5 veces más frecuente); mayúscula solo si el corrector de Apple da la minúscula por mala, para no tocar «universidad» o «internet».
- **Español e inglés a la vez** (`TextEngine`, clase `Language` por idioma): con las últimas 12 palabras calcula el peso de cada idioma (frecuencia de cada palabra en cada vocabulario, más peso a las recientes) y pesa sugerencias, zonas y correcciones por él. Una palabra buena en el otro idioma («meeting») se respeta, pero compite con las correcciones según lo probable que es ese idioma («com» → «con» en español). Tildes solo en el idioma dominante. Si falta `modelo_en.bin`/`vocab_en.tsv`, funciona solo en español.
- **Zonas dinámicas**: la zona táctil de cada letra crece o encoge según su probabilidad, con un núcleo visible que siempre gana. También aprende el desvío de tu dedo en cada tecla y **cuánto se dispersan tus toques**, y con eso ajusta la fuerza de las zonas y el tamaño del núcleo (`TouchModel.zoneParams`, tabla sacada con `modelo/ajustar_zonas.py`). Es lo que más le importa a Adrián: no fallar al escribir.
  - Simulador (`modelo/simular_toques.py`, teclado dividido, 1.500 palabras, dedo con desvío de 0,25 de tecla): palabras con algún fallo 11,1 % sin zonas, 3,6 % con zonas de solo diccionario, 2,3 % con el modelo de IA. Con desvío 0,35: 48 %, 24 %, 19,6 %, y 14,3 % con zonas fuertes. El modelo grande no mejora las zonas frente al pequeño. Con palabras desconocidas (nombres) la IA no aporta y las zonas fuertes estropean algo más: por eso la fuerza depende de tu precisión.
- **Letras de más, de menos o cambiadas** («caasa», «csa», «csaa» → «casa»): además de las sustituciones con la distancia a las teclas y de lo que propone `UITextChecker` (que ya puntúa a −3 por letra de distancia), `correction()` busca en el vocabulario propio todo lo que sale quitando una letra, poniendo una (a–z) o cambiando dos seguidas de orden (`editKeys`, clave como `Fold.looseKey`), con coste `editCost` = −6 (−4,5 si la letra de más está repetida). Medido con `modelo/probar_correccion.py` (v6, 1.000 erratas de chat por tipo, toques simulados en el dividido), sin contar lo que aporte Apple:
  - antes: tecla vecina 99,7 %, falta una letra 0 %, sobra una 0 %, cambiadas 9 %; estropea el 13 % de las palabras raras que no están en el vocabulario (prueba pesimista: quita del vocabulario las palabras más allá de la 15.000);
  - con −6: 99,7 %, 84 %, 96 %, 89 %; estropea el 31 %. Con −3 arregla algo más (90/99/93 %) pero estropea el 53 %; con −8, 72/89/81 % y 23 %.
  - Lo que se estropea se deshace borrando y a la segunda se aprende; las palabras que escribes a menudo, tus contactos y tus sustituciones ya no se corrigen.
- **Mayúscula tras «¿» y «¡»** que abren frase («¿Qué tal?»), pero no tras una coma («Hola, ¿qué tal?»). En campos de nombres (`.words`) también.
- **Espacio y signo tras elegir sugerencia**: la sugerencia pone su espacio detrás; si lo siguiente es un signo (. , ? ! ; : )) el espacio pasa detrás de él («hola ,» → «hola, »), como en el de Apple (`autoSpace`).
- **Olvidar una palabra aprendida**: mantener pulsada una sugerencia abre bajo ella un menú como los de iOS
  (`BarMenu`: encima de las teclas, porque por arriba está la app; crece desde la palabra con un muelle, se cierra
  tocando fuera; la palabra resaltada y las demás apagadas, `SuggestionBar.focusedIndex`) con «Olvidar «x»» en rojo y una
  papelera. Si no la ha aprendido de ti, un aviso. Los avisos de la barra son una cápsula con icono que entra con un
  muelle y se va sola (`SuggestionBar.showToast`). Quita sus usos, su forma, sus parejas, el «no corregir» y lo aprendido por `UITextChecker` (`TextEngine.forget`).
- **Palabras aprendidas en la app** (`App/AprendidasView.swift`, `Shared/Aprendidas.swift`), como «Sustitución de
  texto» de Ajustes: lista con buscador, deslizar para borrar y «Editar»; secciones «Palabras nuevas» (las que no
  están en ningún vocabulario y has escrito 2 veces o más) y «No se corrigen» (`rechazadas`). Solo con datos
  compartidos. La app no tiene el motor: el teclado deja las listas al guardar (`TextEngine.save`) y lo que borras se
  apunta en `olvidarPendientes`, que el teclado olvida del todo al aparecer (`applyPendingForgets`).
- **Comillas y guiones tipográficos**, como el de Apple: «"» → “ (tras espacio, inicio o signo que abre) o ”; «'» →
  ’ tras letra (apóstrofo, parte de la palabra: don’t) o ‘; «--» → —. Salvo que el campo los quite
  (`smartQuotesType`/`smartDashesType` = .no) y en direcciones, correos y códigos. Por dentro el teclado lee ’ como '
  (`before`), así que corrección, deshacer y lo aprendido van igual, y lo que pone lleva ’ (`smart`). Comillas “ ”
  también en español, como el teclado de Apple en iOS (sin comprobar si pone « » en algún caso).
- **Emojis**:
  - Sugerencia en la barra tras una palabra (`Emojis.para`), por orden: el emoji que **tú** sueles poner detrás de esa palabra (2 veces o más; se aprende al ponerlo desde la barra o el panel justo tras la palabra: `parejasEmoji`, entra en la copia y se borra al olvidar la palabra), las risas («jaja…», «jeje…», «xd» → 😂) y las **palabras clave oficiales de Unicode en español** (CLDR `annotations/es.xml` → `Resources/emojis_palabras.tsv` con `modelo/generar_palabras_emoji.py`: 1.115 palabras; nombre del emoji > palabra del nombre > solo palabra clave, y esta última solo con los 100 emojis más usados; fuera las 400 palabras más frecuentes salvo con emoji muy usado y las genéricas como «cara»; prueba también sin la «s» o «es» final). Además, la **bandera de un país** escrito en español o inglés («Italia»,
  «Japan» → 🇮🇹 🇯🇵; nombres de una palabra con `Locale`, `porPais`) y, si escribes en inglés
  (`TextEngine.englishActive`), los emojis cuyo **nombre de Unicode en inglés** lleva la palabra (lo da el iPad:
  «beer» → 🍺 🍻, «dog» → 🐕 🐶 🦮; hasta 3, los de nombre más corto, y solo palabras que llevan 12 emojis o menos,
  así no «face» ni «heart»: `porNombreEN`). Ya no hay lista escrita a mano. Hasta 3 emojis (de cada fuente hasta 3, unidos sin repetir con `Emojis.juntar`; las palabras clave dan hasta 3 por palabra) que comparten el último hueco de la barra, como en el iPhone: se quita la sugerencia menos probable, nunca la corrección marcada ni lo que has escrito tal cual (`placeEmojis`; la barra tiene 5 botones). Elegida mientras escribes la palabra, la deja tal cual y pone el emoji detrás; tras el espacio, solo el emoji.
  - **Solo donde usas emojis, como Apple** (en Mail no, en WhatsApp sí). Un teclado de terceros no sabe en qué app
    está (`_hostBundleID` no va desde iOS 18) ni recibe `conversationContext` (iPadOS 18.4+, para las respuestas
    inteligentes de Apple: probado en Mensajes y WhatsApp, llega vacío). Sí ve cómo es el campo, y esa «huella»
    (`fieldKey`: tipo de teclado, intro, mayúsculas, corrección, ortografía, comillas, intro solo con texto, tipo de
    contenido) distingue Mail (corrección sí, comillas sí, intro siempre), Mensajes (corrección auto, comillas no) y
    WhatsApp (corrección sí, comillas sí, intro solo con texto). Se cuentan los emojis que pones en cada huella
    (`Emojis.puesto(en:)`, `camposEmoji`, entra en la copia; la app tiene «Olvidar dónde uso emojis»). Las palabras
    clave y los tuyos salen si llevas 2 o más en esa huella, si la tecla de intro es «Enviar» o si ya hay un emoji en
    el texto (`emojisHere`); los del modelo, siempre. (Hubo una herramienta para ver la huella manteniendo pulsado
    el 🙂, `showFieldInfo`; se quitó el 5 dic 2026: sin otros teclados no había 🙂 en la barra.)
  - **Buscar emojis**, como en el teclado de Apple: con el panel abierto, la barra enseña el campo «Buscar emoji» a
    la derecha; al tocarlo vuelven las letras, que escriben en la búsqueda (no en el campo), con cursor parpadeante y
    ⓧ para borrarla. Los resultados van a la izquierda (sin nada escrito, los recientes) y se desplazan (`ScrollConBotones`:
    `touchesShouldCancel(in:)` devuelve true, porque por defecto UIScrollView no le quita el toque a un botón y la
    lista, toda de botones, no se movía); al cambiar,
    en cada hueco el de antes se encoge y el nuevo crece, en ola de izquierda a derecha (`updateSearchResults`).
    Tocar uno lo escribe y sigue buscando; borrar sin nada vuelve al panel; la tecla intro es un ✓ azul que vuelve a
    las letras; el botón de cerrar del sistema (`UIButton(type: .close)`, ✕ en círculo gris) a la derecha del campo cierra búsqueda y panel. En los campos sin sugerencias (barra escondida)
    la barra sale mientras el panel o la búsqueda están abiertos (`updateBarVisibility`). Sin descargar nada: (1) por palabras (`Emojis.buscar`), con
    `Resources/emojis_buscar.tsv` (`modelo/generar_busqueda_emoji.py es.xml en.xml`, de CLDR `common/annotations`):
    nombre y palabras clave oficiales de Unicode en español y en inglés de cada emoji, más las de su grupo, que CLDR
    no pone (tramos del panel: «animal» en los 143 animales, «comida», «fruta», «bebida», «deporte», «transporte»,
    «ropa», «música», «dinero»...) y unas de chat («jaja», «cumple», «finde», «playa»...); las banderas, el país con
    `Locale`, y los pocos que faltan (ZWJ), el nombre que da el iPad. Salen los que encajan con todas las palabras
    buscadas (la última a medias; plurales: «animales»), por puntos: nombre en español 10, clave 8, principio del
    nombre 6, de una clave 5, inglés 5/4/3/2; +6 si se llama justo así, hasta +3 si es de los 100 más usados y +2
    si es de tus recientes. Ej.: «perro» → 🐕 🐶 🦮 🐕‍🦺 🐩, «amor» → ❤️ 🥰 😍 💕, «coche» → 🚗 🚒 🚓. (2) Con la
    IA (`TextEngine.searchEmojis`, solo con palabras enteras que conoce): lo buscado como frase y los emojis más
    probables detrás, divididos por su probabilidad sin contexto elevada a 0,5 para que no salgan siempre 😂 ❤️
    (`modelo/probar_busqueda_emojis.py`: «cumple» → 🎂 🥳 🎊, «finde» → 🤙 🍻, «resaca» → 😣 🥴, «asco» → 🤢 🤮; solo
    los 307 emojis del modelo). Si por palabras sale alguno, solo esos, como en el de Apple (la IA detrás
    metía los de siempre: 😂 💩 😒 tras «perro»); la IA solo cuando no hay ninguno, hasta 8.
  - Panel con el botón 🙂 a la izquierda de la barra (si no hay otros teclados instalados, iOS no pide el globo — `needsInputModeSwitchKey` — y el 🙂 va en el sitio del globo, como tecla, y sale de la barra; `kbEmojiKey`): ocupa el sitio de las teclas, se desplaza en horizontal, recientes (`emojisRecientes`, 32) y 8 categorías como las de Apple; abajo «ABC», las pestañas y borrar (mantener repite). No hay en los campos sin barra (direcciones, correos).
  - **Todos los emojis de Unicode** (`Keyboard/Resources/emojis.tsv`, 1.923 emojis y 1.660 variantes de tono, Unicode 18.0), generados con `modelo/generar_emojis.py` desde `emoji-test.txt` de unicode.org (para actualizar: descargar el nuevo y volver a ejecutarlo). Orden de Unicode, que es el que sigue Apple; caras y personas juntas y actividades antes que viajes, como en el de Apple.
  - Solo se enseña lo que el iPad sabe dibujar: hasta la versión de emoji que trae seguro su iPadOS (17.0: 15.0, 17.4: 15.1, 18.4: 16.0) y los más nuevos si la fuente `AppleColorEmoji` los dibuja como un solo dibujo (`Emojis.dibujable`, CoreText).
  - **Tonos de piel**: mantener pulsado un emoji que los tiene abre encima la fila con el amarillo y los 5 tonos; se desliza y se suelta. El tono elegido se recuerda para ese emoji (`tonosEmoji`, entra en la copia) y se usa en el panel y en las sugerencias de la barra. De los de dos personas solo los de un mismo tono (los de dos tonos distintos, no).
- **Ajustes en la app** (`Shared/Ajustes.swift`, en el almacén compartido; todos activados por defecto): autocorrección (sin ella la corrección se ofrece en la barra pero el espacio no la pone, y no hay tildes en la palabra anterior ni al cerrar la pregunta), mayúscula al empezar frase, punto con doble espacio, sugerir emojis, sonido y vibración. Sin datos compartidos la app no puede cambiarlos. Entran en la copia de seguridad.
- **CI**: si falla la compilación, los errores salen también como anotaciones (`::error::`), que se leen desde la API pública de check-runs sin descargar el registro.
- **Claro/oscuro**: colores dinámicos heredados del teclado del sistema, así que cambian en directo y siguen el modo de la app.
- **Pulsaciones perdidas en el borde de las teclas** (4 dic 2026): con el diagnóstico se vio que esos
  toques ni llegaban al teclado. Causa (confirmada en el iPad): **iOS no entrega los toques en zonas
  totalmente transparentes de un teclado de terceros**, y los huecos entre teclas eran `.clear`. Ahora el
  fondo del teclado y de la barra es casi invisible (`KeyboardView.touchableClear`: 0,5 %, negro en oscuro y
  blanco en claro; blanco al 1 % se notaba). **Nunca usar `.clear` de fondo**, ni bajar de 0,4 % (en 8 bits
  se queda en cero). Además: sin `delaysTouchesBegan` en los reconocedores de gestos sobre el teclado,
  gestos de dos dedos con más recorrido (pellizco 30 pt, trackpad 26 pt), zona táctil 16 pt por encima de
  la fila de arriba y sugerencias recalculadas una vez por vuelta del bucle.
- Para encontrarlo se usó un **diagnóstico de toques** temporal (un punto de color por toque según lo que
  pasaba con él; sin punto = no llegó al teclado). Se quitó después; está en el historial de git
  (commit «Toques en el borde de las teclas…» y anteriores) por si hace falta otra vez.
- **Dividir/juntar**: durante el gesto el alto es el del modo mayor y solo cambia al empezar y al acabar
  (cambiarlo en cada fotograma hace que iPadOS redimensione todo y la animación va a trompicones).
  `updateHeight()` no actúa mientras `kb.isMorphing`.
- El botón de pegar lo pone iPadOS en su barra (deshacer/rehacer/pegar), que aparece sobre cualquier teclado de terceros y no se puede quitar. La barra de sugerencias propia va debajo, con 44 pt de alto.

## Lo que Apple no permite (decidido, no insistir)

- Usar el **motor predictivo y de autocorrección del teclado de Apple**. No hay API para terceros.
- Leer **códigos de SMS (OTP)**: solo los ve el teclado del sistema. Adrián lo descarta.
- **Dictado**, campos de contraseña y teclados de teléfono (iOS pone ahí el teclado del sistema).
- El teclado no puede flotar ni despegarse del borde de abajo.
- Límite de memoria de la extensión de unos 48 MB: el modelo va en int8 y mapeado del fichero (las matrices no se cargan en memoria, se leen del fichero).

## Modelo de idioma (`modelo/`)

- Transformer pequeño propio: 11,4 M parámetros, dim 256, 4 capas, 4 cabezas, contexto de 64 tokens y vocabulario de 32.000 palabras. Exportado a int8 ocupa 11,6 MB (formato `TKLM`, ver `comun.py`).
- Datos: FineWeb-2 español, quedándose con **todas las páginas .es/.cat/.eus/.gal y el 20 % del resto**, para que sea español de España (vosotros, móvil, ordenador…). Son 150 M de tokens.
- Scripts:
  - `entrenar.bat` instala el entorno (Python + PyTorch CUDA), prepara los datos si no están, entrena y abre `progreso.html`, una página con gráficas en vivo.
  - `preparar_datos.py`, `entrenar.py`, `probar.py`. `probar.py` hace la inferencia de referencia en numpy, la que replica `NeuralLM.swift`.
- **Primer entrenamiento** (portátil, RTX 4060, 60 min): pérdida 4,70; acierta la siguiente palabra a la primera el 15,3 % de las veces y entre 3 sugerencias el 27,3 %. **Fue muy lento** (5.000 tokens/s): con un lote de 256 no cabía en los 8 GB de VRAM y Windows usó la RAM del sistema. Solo vio un 10 % de los datos. **Ya está corregido** (lote 64 por defecto; la ventana muestra la VRAM usada).
- Este primer modelo **ya va dentro de la app** desde la versión siguiente a v1.0.11.
- **Segundo entrenamiento** (4 dic 2026, sobremesa RTX 4080): siguiendo desde el checkpoint, 30 min con
  lote 256 y 10 min de cierre con lr bajo (`--seguir --minutos 10 --batch 256 --lr 2e-4`):
  pérdida **4,115**, acierta a la primera el **20,3 %** y entre 3 sugerencias el **34,6 %**. Va en la app.
  - La 4080 va a ~380k tokens/s. Lote 512 ya no cabe (Windows tira de la RAM), y `torch.compile` solo da un 3 %.
  - El modelo de 11 M parámetros **se ha estancado**: casi todo son los 32.000 embeddings y las 4 capas
    tienen solo ~3 M. Lo que más ayudó al final fue el cierre con lr bajo.
  - Siguiente paso posible: modelo más grande desde cero (p. ej. `--dim 384 --capas 6 --cabezas 6`, ~23 MB;
    `NeuralLM.swift` lee el tamaño del fichero, no hay que tocar la app; probar memoria en el iPad) y/o texto
    más conversacional (mensajes, subtítulos), porque FineWeb son páginas web.
  - `ampliar_datos.py` añade texto de FineWeb-2 (desde el final del dataset, sin repetir) con el mismo
    vocabulario; `entrenar.py` usa todos los `datos/tokens_train*.bin`.
  - El punto de guardado de la Release `datos-entrenamiento` sigue siendo el del primer entrenamiento.
- **Modelo grande** (4 dic 2026, 90 min desde cero, `--dim 384 --capas 6 --cabezas 6 --batch 256 --lr 1e-3`):
  23 M parámetros, 23,3 MB; pérdida **4,02** y 1-2 puntos más de acierto que el pequeño en todo. Va en la app.
  Copia en `modelo/respaldo_v3_grande` (el pequeño en `respaldo_v2`).
- **Tildes**: la web está llena de «hola que tal estas» sin tildes y el modelo lo copiaba (tras «hola», «que» 37
  veces más probable que «qué»). `filtrar_tildes.py` deja solo las líneas con alguna tilde o eñe (92 % de los
  tokens; las que caen son cortas e informales) y se reajusta el modelo media hora con
  `entrenar.py --seguir --corpus tildes ... --lr 3e-4 --minutos 30`. Probado antes con reglas de dos palabras
  sacadas del corpus («que tal» → «qué tal»): no sirven, lo que decide está más lejos en la frase.
  Resultado (va en la app, copia en `respaldo_v4_tildes`): pérdida en frases con tildes 4,00 → 3,96; «¿como» →
  «cómo» 55 veces más probable (antes 13), «hola, cómo estas» → «estás» 56 (antes 16), «amigo mio» → «mío» 3,6
  (antes 1,5). «hola que» → «qué» sigue sin poder saberse mirando solo hacia atrás: haría falta corregir la palabra
  anterior al escribir la siguiente («que tal» → «qué tal»), como hace el teclado de Apple: hecho, ver
  `previousAccentFix` arriba.
- **Inglés**: los scripts aceptan `TECLADO_IDIOMA=en` (datos en `datos_en/`, salida en `salida_en/`, ficheros
  `vocab_en.tsv` y `modelo_en.bin`). `preparar_datos.py` baja FineWeb inglés (muestra de 10 B); 200 M tokens en
  ~5 min. Modelo pequeño (256×4), 60 min (4 dic 2026): pérdida 4,50, acierta la 1ª sugerencia el 19 %, 11,6 MB.
  Va en la app (`modelo_en.bin`, `vocab_en.tsv`); copia en `respaldo_en_v1`. «Thank you so» → much 91 %,
  «I dont» → don't ×52, «I think its» → it's ×38 pero «the dog wagged its» se queda.
  **v2 grande con subtítulos y emojis (5 dic 2026, va en la app, copia en `respaldo_en_v2_grande`)**: como el
  español v7 pero desde cero, `entrenar_en_grande.sh` (2 h 03 min + 12 min de cierre con lr 2e-4, 384×6, 23 M
  parámetros, 23,4 MB). Datos: web 199 M tokens + subtítulos en inglés 199 M (`TECLADO_IDIOMA=en
  bajar_subtitulos.py --max-mb 900`: 22.054 títulos de 2012–2023, 29 M frases; la mitad pasa por
  `preparar_movil.py`) + tuits en inglés con 210 emojis 29 M (`vocab_en.tsv` de 32.210; el de antes en
  `vocab_en_sin_emojis.tsv`). Validación `tokens_val_todo.bin` = web + conversación + tuits.

  | modelo | web (`tokens_val.bin`) | conversación (`tokens_val_charla.bin`) |
  |---|---|---|
  | v1 pequeño | 4,511 / 25,8 % | 4,276 / 25,3 % |
  | **v2 grande** | **4,408 / 27,2 %** | **3,730 / 31,2 %** |

  Emojis (`probar_emojis.py --modelo salida_en`): en tuits, donde iba un emoji, el más probable es ese el 25 %
  (entre 3, el 40 %), como el español. «happy birthday» → 🎂 🥳 🎉, «hahaha» → 😂 🤣, «thank you so much» → 🙏 ❤️,
  «congratulations» → 🎉 👏 🥳, «game day» → 🏈, «let's grab some beers» → 🍻. En web casi nunca enseña uno.
  Antes se probó solo reajustar el v1 con los tuits (lr 3e-4 y 1e-4): no aprendía los emojis; hacía falta más
  modelo y entrenarlo desde cero con todo.
- **Subtítulos** (para que hable como en un chat y ponga «¿qué tal?»): `bajar_subtitulos.py` lee solo el índice
  del zip de OpenSubtitles 2024 (OPUS, 10 GB) y baja por rangos una versión por título de 2012–2023 (17.785
  títulos, 700 MB, 21,8 M frases). `preparar_subtitulos.py --entrada datos/subtitulos/es_actual.txt` quita
  acotaciones y rótulos, tira los tramos sin tildes (15 %) y junta 1-4 frases como mensajes: 130 M tokens
  (`tokens_charla_sub*.bin`, dos copias para que pesen casi la mitad) + `tokens_charla_web.bin` (= tildes).
  Reajuste: `entrenar.py --seguir --corpus charla --dim 384 --capas 6 --cabezas 6 --batch 256 --lr 3e-4
  --minutos 30`. `evaluar.py` compara modelos en conversación y en web con las mismas frases.
  Resultado (v5, copia en `respaldo_v5_charla`): pérdida en diálogo 4,11 → 3,61, en web con tildes 3,96 → 4,04.
  Pero «hola que tal» seguía sin tilde: en los subtítulos siempre pone «Hola, ¿qué tal?» y sin signos el modelo
  no reconocía el contexto. `preparar_movil.py` hace una copia «escrita en el móvil» (70 % sin ¿¡, 50 % sin comas,
  30 % sin punto final, con las tildes) que sustituye a `tokens_charla_sub_b.bin`, y se sigue 25 min con `--lr 2e-4`.
  **v6 (copia en `respaldo_v6_movil`)**, pérdida con `evaluar.py`:

  | modelo | diálogo sin signos | diálogo | web con tildes |
  |---|---|---|---|
  | v4 tildes | 4,53 | 4,11 | **3,96** |
  | v5 subtítulos | 4,09 | 3,61 | 4,04 |
  | **v6 móvil** | **3,94** | **3,61** | 4,03 |

  Ventaja de la tilde (v4 → v6): «hola que» + tal ×0,1 → ×2,3; «Que» + tal ×0,8 → ×30; «Hola, que» + tal ×1 → ×11;
  «hola qué tal estas» → estás ×0,7 → ×25; «amigo mio» → mío ×4 → ×104. Las reglas fijas siguen para lo que no llega.
  Medido con `probar_tildes.py` en web, v5 (×5): arregla el 82,8 % y estropea el 0,60 % (v4: 79,0 % y 0,43 %).
  Zonas con v6 (`simular_toques.py --dividido --val ...`, 2.000 palabras, palabras con alguna letra fallada, con los ajustes de `zoneTable`): en chat (`tokens_val_movil.bin`) dedo preciso (0,25) 2,8 % frente a 3,5 % con v4, dedo descuidado (0,35) 14,0 % frente a 15,7 %; en web (`tokens_val.bin`) prácticamente igual: 2,5 % frente a 2,4 % y 14,4 % frente a 13,8 %. La tabla de fuerza y núcleo sigue siendo la buena con v6.
  **v7 con emojis (va en la app, copia en `respaldo_v7_emojis`)**: el v6 con 307 emojis al final del vocabulario
  (32.307; las palabras no cambian de id).
  - Datos: 4 de los 166 ficheros de `pysentimiento/spanish-tweets` (Hugging Face, tuits de 2019, 14,4 M) en
    `datos/tuits/`. `preparar_tuits.py` quita retuits, menciones, enlaces y etiquetas y se queda con los que están en
    español (85 % de palabras en el vocabulario) y llevan emoji: 1,5 M tuits, 29 M tokens, 2,5 M emojis. Elige los
    emojis con 300 usos o más en el primer fichero (307, el 91 % de los usos), sin tono de piel, y escribe
    `tokens_charla_tuits.bin` (+ copia `_b`, así pesan un 9 % de la mezcla) y `tokens_val_tuits.bin`. El vocabulario
    de antes queda en `datos/vocab_es_sin_emojis.tsv`.
  - Tokenizador (`comun.py` y `Tokenizer.swift`, iguales): un emoji es un token (dibujo + selector, tono y uniones con
    ZWJ, o bandera), normalizado sin tono ni FE0F (`emoji_clave` / `emojiKey`); en Python solo con
    `tokenize(..., emojis=True)` para no cambiar los corpus de antes. Un emoji que no está en el vocabulario se quita
    (en Swift también, no pasa a <unk>).
  - `ampliar_vocab_emojis.py` añade las filas (media de las palabras + ruido) y deja el checkpoint sin optimizador;
    `entrenar.py --seguir --corpus charla --val tokens_val_mezcla.bin --dim 384 --capas 6 --cabezas 6 --batch 256
    --lr 3e-4 --minutos 60` (`tokens_val_mezcla.bin` = validación de chat + de tuits, para que el mejor punto cuente
    los emojis).
  - Palabras, con `evaluar.py` (pérdida / acierto 1.ª): chat sin signos 3,936 / 30,3 % → 3,934 / 30,3 %; diálogo
    3,610 / 32,8 % → igual; web con tildes 4,026 / 26,8 % → 4,046 / 26,7 %. No empeora en lo que importa.
  - Emojis, con `probar_emojis.py`: en tuits, donde iba un emoji, el más probable es ese el 25 % (entre 3, el 38 %).
    Frases: «te quiero mucho» → ❤️, «me muero de risa» → 😂, «qué ganas de verte» → 😍, «enhorabuena» → 👏,
    «qué asco» → 🤢, «buenas noches» → 😴. Las probabilidades son bajas (tras una frase casi siempre va otra palabra).
  - Umbral para enseñarlo (`TextEngine.emojiThreshold` = 0,005, solo tras un espacio; da hasta 3, `nextEmojis`):
    tras una palabra en tuits se enseña en el 20 % de las posiciones y acierta el 16 % de los emojis; en chat sin
    emojis solo en el 0,3 %. Con 0,002: 30 % / 17 % y 0,8 % en chat; exigir que destaque entre los emojis (20–40 %
    de su probabilidad) pierde muchos aciertos. Orden en la barra tras un espacio: el tuyo tras esa palabra → el del
    modelo → el de las palabras clave (`emojiSuggestion`).
  - Qué 3 del modelo (`modelo/probar_orden_emojis.py`, tuits donde iba un emoji): los 3 más probables salen mucho
    😂 ❤️ 😍, que van detrás de todo. Ahora el primero es el más probable (tiene que pasar el umbral) y los otros dos,
    entre los de probabilidad ≥ 0,002 (`emojiFloor`), los de mayor log p − 0,5 · log p sin contexto
    (`Language.emojiPrior`, lo mismo que en la búsqueda): acierta igual o algo más (33,4 % frente a 33,2 %; con
    alfa 0,3 y suelo 0,001, 34,0 %) y son más concretos: «qué asco de lluvia» 😭 😍 → 😭 🥵 🌧️, «por fin viernes»
    🙌 😍 🤩 → 🙌 🤩 💃.
- Modelos grandes preentrenados (GPT-2 español, Salamandra, Qwen…) no caben en un teclado (memoria, velocidad
  por pulsación). Se habló de usarlos como «profesor» (texto conversacional sintético) pero se aparcó: Adrián casi
  no usa la barra de sugerencias; lo suyo son las zonas y la autocorrección.

### Continuar el entrenamiento en otro PC (p. ej. el sobremesa con RTX 4080)

1. Clonar el repo, o descargar el ZIP desde GitHub.
2. Doble clic en `modelo\descargar_datos.bat`: baja de la Release `datos-entrenamiento`
   los datos preparados (≈300 MB), el vocabulario y el punto de guardado (`checkpoint.pt`).
3. En una ventana de comandos, dentro de `modelo`:
   ```
   entrenar.bat --seguir --minutos 90 --batch 128
   ```
   (`--seguir` continúa desde `checkpoint.pt` con un lr más bajo; con 16 GB de la 4080 cabe un lote de 128).
4. Al terminar, copiar `modelo\salida\modelo_es.bin` y `modelo\salida\vocab_es.tsv` a
   `Keyboard\Resources\`, hacer commit y push. GitHub compila una IPA nueva con el modelo.

## Cómo trabaja Claude en este proyecto

- Adrián prefiere que Claude haga las cosas él mismo, pidiendo permiso antes. En el sobremesa el proyecto está en `C:\Claude\teclado-ipad` (no hay D:).
- GitHub Actions compila en el Mac de **Intel** (`macos-15-intel`) por defecto: los de Apple Silicon se quedaban en cola o fallaban por falta de capacidad. A mano se puede elegir el otro.
- En el chat, Claude solo puede usar un ordenador a la vez (el que tiene la app de escritorio enlazada con una carpeta). No puede abrir programas de Windows: los `.bat` los lanza Adrián.
- Push a GitHub: en la sesión anterior se hizo con `gh` dentro de la máquina virtual del ordenador enlazado, iniciando sesión con el **código de dispositivo** de GitHub (cuenta personal **adrianmc0408**, no la del trabajo).
- Para medir el aspecto del teclado de Apple: capturas de pantalla del iPad (2× = píxeles/2 en puntos) y medición con PIL/scipy.

## Ideas pendientes

- **Licencias para vender la app**: ver `LICENCIAS.md`. Los tuits (v7 y el inglés con emojis) y los subtítulos (v5–v7) no tienen licencia comercial clara; FineWeb, Unicode y el código sí. Para vender: modelo español reajustado desde el v4 con datos limpios (Common Voice CC0, Tatoeba, OpenAssistant) y créditos en la app.

- Si la corrección de letras de más o de menos estropea demasiadas palabras raras al usarla: subir `editCost` a −7 u −8 (ver tabla arriba).
- **Emojis en inglés**: palabras clave con CLDR `en.xml` (según el idioma con el que escribes). La IA con emojis en
  inglés ya está (modelo inglés v2). Falta probar en el iPad el umbral de emojis con el inglés (`emojiThreshold`).
- Ajustes que Adrián pida al probar: tamaños, sensibilidad del deslizamiento, del trackpad, etc.
- Opcional: sugerencias en el hueco central del teclado dividido; teclas en minúscula como opción;
  más idiomas.
