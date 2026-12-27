# Balance DPS

WoW-Forever-Addon für Balance-Druiden auf Level 60. Es zeigt den nächsten Spell für ein einzelnes Ziel an und drückt nichts selbst. Unterstützt wird nur der englische Client.

- **Mitte, groß:** nächster Spell. Rot heißt außer Reichweite. Während eines Casts steht hier der laufende Spell und wird von links nach rechts dunkel.
- **Links:** Restzeit von Moonfire (oben) und Insect Swarm (unten)
- **Rechts:** übernächster Spell, während eines Casts der nächste (oben), und Eclipse (unten, mit Restzeit und Stacks)

Die Tastenkürzel stehen auf beiden Spell-Icons.

Vorausgesetzt werden maximale Spell-Ränge, Eclipse und 5/5 Starlight Wrath. Nature's Splendor wird automatisch erkannt.

## Installation (Linux)

Den Addon-Ordner einmalig verlinken, danach reichen `git pull` und `/reload`:

```bash
ln -s /pfad/zum/repo/BalanceDPS "/pfad/zu/World of Warcraft/<Forever-Ordner>/Interface/AddOns/BalanceDPS"
```

## Priorität

1. Moonkin Form, falls nicht aktiv
2. Vor dem Kampf: 2x Wrath
3. Insect Swarm, wenn es fehlt und das Ziel noch lange genug lebt
4. Moonfire, wenn es fehlt und das Ziel noch lange genug lebt
5. Wrath, wenn ein DoT während des nächsten Starfire ausläuft und höchstens 2 Eclipse-Stacks da sind
6. Starfire mit Eclipse
7. Wrath

Grundlage ist die [MythicSim-Rotation](https://mythicsim.com/wow-forever/sim?spec=balance-druid). Nicht enthalten: Innervate und Elune's Light. Mana ist für Addons im Kampf nicht lesbar.

## Optionen

Ein Klick auf den Minimap-Button oder `/bdps` öffnet die Optionen: ein- und ausblenden, immer oder nur im Kampf anzeigen, Größe, Verschieben und Demo.

| Befehl | Wirkung |
|---|---|
| `/bdps` | Optionen öffnen |
| `/bdps unlock`, `/bdps lock` | Anzeige verschieben, fixieren |
| `/bdps scale 1.2`, `/bdps reset` | Größe ändern, Position zurücksetzen |
| `/bdps toggle` | ein- und ausblenden |
| `/bdps demo` | 60 Sekunden simulierter Kampf |
| `/bdps diag` | zeigt, welche Daten das Spiel lesen lässt |
| `/bdps log` | Aufzeichnung starten/stoppen |
| `/bdps splendor on/off/auto` | Nature's Splendor von Hand setzen |

## Wie es rechnet

Das Spiel versteckt Buffs und Debuffs im Kampf vor Addons. Eclipse und DoTs werden deshalb aus den eigenen Casts mitgerechnet:

- Ein Wrath gibt 2 Eclipse-Stacks (maximal 4, 15 s), ein Starfire verbraucht einen.
- Die Castzeit von Starfire verrät, ob Eclipse wirklich aktiv war, und korrigiert die Anzeige.
- Resists auf dem Ziel nehmen DoTs zurück, außerhalb von Gruppen auch Eclipse.
- DoTs werden pro Ziel gemerkt. In Instanzen klappt das nur, solange die Nameplate des Ziels sichtbar bleibt.

## Sterbende Ziele

Neue DoTs werden nur empfohlen, wenn sie voraussichtlich voll durchlaufen:

- **Bosse:** nicht mehr unter 7 % Leben
- **Andere Gegner:** nicht mehr unter DoT-Dauer / erwartete Lebenszeit, bei 15 s und 60 s also unter 25 %
- **Spieler:** keine Grenze

Die erwartete Lebenszeit ist der Mittelwert der letzten 5 Kills, getrennt nach solo und Gruppe. Gelernt wird nach Name, oder nach Level und Elite-Status, wo das Spiel den Namen versteckt. Vor dem ersten Kill gelten 45 s für Elites und 20 s für normale Gegner.

Lebenspunkte sind für Addons nicht lesbar. Das Addon zeichnet deshalb zwei Empfehlungen übereinander, eine mit und eine ohne DoTs, und das Spiel blendet die passende ein. `next=` in der Aufzeichnung ist immer die Empfehlung mit DoTs.

## Testen

Ohne Spiel, mit simulierten Bossfights:

```bash
luajit tests/run.lua
```

Im Spiel:

1. `/bdps demo` prüft Anzeige und Position.
2. `/bdps diag` einmal außerhalb und einmal im Kampf ausführen.
3. `/bdps log`, dann gegen einen zähen Gegner kämpfen, wieder `/bdps log` und `/reload`.
4. Die Ergebnisse stehen in `WTF/Account/<ACCOUNT>/SavedVariables/BalanceDPS.lua`.
