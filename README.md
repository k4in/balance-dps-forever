# Balance DPS

WoW-Forever-Addon für Balance-Druiden auf Level 60. Es zeigt den nächsten Spell an und drückt nichts selbst.

- **Großes Icon:** nächster Spell, unten rechts das Tastenkürzel. Rot heißt außer Reichweite.
- **Kleines Icon rechts:** übernächster Spell
- **Untere Reihe:** Eclipse (Restzeit oben links, Stacks unten rechts), Insect Swarm, Moonfire

Vorausgesetzt werden maximale Spell-Ränge, Eclipse und 5/5 Starlight Wrath. Nature's Splendor wird automatisch erkannt.

## Installation (Linux)

Den Addon-Ordner einmalig verlinken, danach reichen `git pull` und `/reload`:

```bash
ln -s /pfad/zum/repo/BalanceDPS "/pfad/zu/World of Warcraft/<Forever-Ordner>/Interface/AddOns/BalanceDPS"
```

## Priorität

1. Moonkin Form, falls nicht aktiv
2. Vor dem Kampf: 2x Wrath
3. Insect Swarm, wenn es fehlt
4. Moonfire, wenn es fehlt
5. Wrath, wenn ein DoT während des nächsten Starfire ausläuft und höchstens 2 Eclipse-Stacks da sind
6. Starfire mit Eclipse
7. Wrath

Grundlage ist die [MythicSim-Rotation](https://mythicsim.com/wow-forever/sim?spec=balance-druid). Nicht enthalten: Innervate, Elune's Light und alle Regeln zur Restkampfzeit. Mana und Lebenspunkte des Bosses sind für Addons im Kampf nicht lesbar.

## Befehle

| Befehl | Wirkung |
|---|---|
| `/bdps unlock`, `/bdps lock` | Anzeige verschieben, fixieren |
| `/bdps scale 1.2`, `/bdps reset` | Größe ändern, zurücksetzen |
| `/bdps toggle` | ein- und ausblenden |
| `/bdps aoe` | Hurricane-Modus an/aus, auch als Makro nutzbar |
| `/bdps demo` | 60 Sekunden simulierter Kampf |
| `/bdps diag` | zeigt, welche Daten das Spiel lesen lässt |
| `/bdps log` | Aufzeichnung starten/stoppen |
| `/bdps splendor on/off/auto` | Nature's Splendor von Hand setzen |

## Wie es rechnet

Das Spiel versteckt Buffs und Debuffs im Kampf vor Addons. Eclipse und DoTs werden deshalb aus den eigenen Casts mitgerechnet:

- Ein Wrath gibt 2 Eclipse-Stacks (maximal 4, 15 s), ein Starfire verbraucht einen.
- Die Castzeit von Starfire verrät, ob Eclipse wirklich aktiv war, und korrigiert die Anzeige.
- Resists auf dem Ziel nehmen DoTs zurück, außerhalb von Gruppen auch Eclipse.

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
