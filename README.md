# Cachetedad

Addon de hermandad para WoW Forever: quién es quién en la hermandad, qué tiene cada uno y quién puede fabricar cada cosa. Los datos viajan por el canal de la hermandad entre quienes tienen el addon.

Guild addon for WoW Forever: who is who in the guild, what each member has and who can craft each item. Data travels over the guild channel between members who have the addon.

## Instalación

1. Descarga el último `Cachetedad-<versión>.zip` desde https://github.com/rmjourdan/Cachetedad/releases/latest
2. Descomprímelo dentro de `World of Warcraft/_forever_/Interface/AddOns`. Debe quedar la carpeta `Interface/AddOns/Cachetedad`.
3. Entra al juego, o escribe `/reload` si ya estabas dentro.

Abre la ventana con `/kht`. Para compartir tus recetas, abre una vez la ventana de cada profesión; el banco se comparte al abrirlo.

## Install

1. Download the latest `Cachetedad-<version>.zip` from https://github.com/rmjourdan/Cachetedad/releases/latest
2. Unzip it into `World of Warcraft/_forever_/Interface/AddOns`. You should end up with `Interface/AddOns/Cachetedad`.
3. Log in, or type `/reload` if you are already in game.

Open the window with `/kht`. To share your recipes, open each profession window once; your bank is shared when you open it.

## Comandos / Commands

| Comando | Qué hace / What it does |
|---|---|
| `/kht` | Abre o cierra la ventana / Opens or closes the window |
| `/kht buscar [texto o enlace]` | Sin texto: todo lo compartido, agrupado por profesión (con subgrupos por pieza o tipo) y clase de objeto. Con texto: quién lo tiene o fabrica / No text: everything shared, grouped by profession (split by piece or kind) and item class. With text: who has or crafts it |
| `/kht main [nombre]` | Marca tu main; tus otros personajes se ven como alts / Sets your main; your other characters show as alts |
| `/kht sync` | Pide ya los datos que te falten / Asks the guild for missing data now |
| `/kht versiones` | Versión de cada miembro / Each member's version |
| `/kht diag` | Enviados, recibidos, rechazados, qué frena los envíos, memoria, tus recetas por profesión y acciones bloqueadas / Sent, received, rejected, what holds sends, memory, your recipes per profession and blocked actions |
| `/kht probe` | APIs disponibles en tu cliente / APIs available in your client |
