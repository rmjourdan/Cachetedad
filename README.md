# Cachetedad

Addon de hermandad para WoW Forever: quién es quién en la hermandad, qué tiene cada uno y quién puede fabricar cada cosa. Los datos viajan por el canal de la hermandad entre quienes tienen el addon.

Guild addon for WoW Forever: who is who in the guild, what each member has and who can craft each item. Data travels over the guild channel between members who have the addon.

## Instalación

**Fácil (Windows):**
1. Descarga `Instalar-Cachetedad.bat` desde https://github.com/rmjourdan/Cachetedad/releases/latest
2. Haz doble clic. Busca tu carpeta de WoW Forever (o te pide elegirla), descarga la última versión y la deja en `Interface/AddOns/Cachetedad`.
3. Entra al juego, o escribe `/reload` si ya estabas dentro.

Windows puede avisar que el archivo viene de internet ("Windows protegió su PC"): pulsa "Más información" y luego "Ejecutar de todas formas". El navegador también puede pedir confirmar la descarga ("Conservar"). El script solo escribe en la carpeta `AddOns/Cachetedad`; nunca toca `WTF` ni tus datos guardados.

**Actualizar:** haz doble clic en `Actualizar-Cachetedad.bat`, dentro de `Interface/AddOns/Cachetedad`. Si ya tienes la última versión, no cambia nada. Guarda la versión anterior y la restaura si algo falla.

**Manual:**
1. Descarga el último `Cachetedad-<versión>.zip` desde https://github.com/rmjourdan/Cachetedad/releases/latest
2. Descomprímelo dentro de `World of Warcraft/_forever_/Interface/AddOns`. Debe quedar la carpeta `Interface/AddOns/Cachetedad`.
3. Entra al juego, o escribe `/reload` si ya estabas dentro.

Abre la ventana con `/kht`. Para compartir tus recetas, abre una vez la ventana de cada profesión; el banco se comparte al abrirlo.

## Install

**Easy (Windows):**
1. Download `Instalar-Cachetedad.bat` from https://github.com/rmjourdan/Cachetedad/releases/latest
2. Double-click it. It finds your WoW Forever folder (or asks you to pick it), downloads the latest version and puts it in `Interface/AddOns/Cachetedad`.
3. Log in, or type `/reload` if you are already in game.

Windows may warn that the file comes from the internet ("Windows protected your PC"): click "More info", then "Run anyway". Your browser may also ask you to confirm the download ("Keep"). The script only writes to the `AddOns/Cachetedad` folder; it never touches `WTF` or your saved data.

**Update:** double-click `Actualizar-Cachetedad.bat` inside `Interface/AddOns/Cachetedad`. If you already have the latest version, nothing changes. It keeps the previous version and restores it if anything fails.

**Manual:**
1. Download the latest `Cachetedad-<version>.zip` from https://github.com/rmjourdan/Cachetedad/releases/latest
2. Unzip it into `World of Warcraft/_forever_/Interface/AddOns`. You should end up with `Interface/AddOns/Cachetedad`.
3. Log in, or type `/reload` if you are already in game.

Open the window with `/kht`. To share your recipes, open each profession window once; your bank is shared when you open it.

## Comandos / Commands

| Comando | Qué hace / What it does |
|---|---|
| `/kht` | Abre o cierra la ventana / Opens or closes the window |
| `/kht buscar [texto o enlace]` | Sin texto: todo lo compartido, agrupado por profesión (con subgrupos por pieza o tipo) y clase de objeto. Con texto: quién lo tiene o fabrica / No text: everything shared, grouped by profession (split by piece or kind) and item class. With text: who has or crafts it |
| `/kht faltan` | Recetas que te faltan, de dónde salen y quién de la hermandad ayuda; con Polestar, "Ir" te lleva / Recipes you are missing, where they come from and who in the guild can help; with Polestar, "Go" takes you there |
| `/kht main [nombre]` | Marca tu main; tus otros personajes se ven como alts / Sets your main; your other characters show as alts |
| `/kht sync` | Pide ya los datos que te falten / Asks the guild for missing data now |
| `/kht versiones` | Versión de cada miembro / Each member's version |
| `/kht errores` / `/kht errors` | Errores propios de Cachetedad (para copiar y pegar) y los que informan los demás de la hermandad; `/kht errores test` provoca uno de prueba / Cachetedad's own errors (to copy and paste) and the ones guildmates report; `/kht errors test` raises a test one |
| `/kht diag` | Enviados, recibidos, rechazados, qué frena los envíos, memoria, tus recetas por profesión, acciones bloqueadas y cómo se comprobó tu fila de la hermandad / Sent, received, rejected, what holds sends, memory, your recipes per profession, blocked actions and how your guild roster row was proven |
| `/kht probe` | APIs disponibles en tu cliente / APIs available in your client |
| `/kht probe recetas` | Con una ventana de profesión abierta: qué dice el cliente de las recetas que faltan / With a profession window open: what the client says about missing recipes |
