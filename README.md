# Too-Many-Divers

> A [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) mod for **Subnautica 2** that removes the default 4-player co-op cap,
> with an optional **Voice** add-on that enables proximity voice chat for up to 9 players.

![License](https://img.shields.io/badge/license-Apache2.0-blue)
![Status](https://img.shields.io/badge/stable-confirmed_16_players-green)
![UE4SS](https://img.shields.io/badge/UE4SS-3.0.1-orange)

---

## Versions

| Version | Status | Max Players | Download |
|---|---|---|---|
| **Stable** | ✅ Confirmed up to 9 players | 16 (max 64) | [Latest Release](https://github.com/Zeusfail/Too-Many-Divers/releases/latest) |
| **Voice add-on** | 🧪 Slots verified in-game, not yet tested with 5+ real players | Voice for 9 | [Latest Release](https://github.com/Zeusfail/Too-Many-Divers/releases/latest) |

| Package | Who installs it | What it does |
|---|---|---|
| `TooManyDivers` | **Host only** | Raises the player cap (4 → 16, up to 64) |
| `TooManyDiversVoice` | **Every player** | Proximity voice chat for up to 9 players (game default: 4) |

> 💾 Always back up your save files before using this mod.

---

## How It Works

### Architecture

Too-Many-Divers patches Subnautica 2's session limits **at runtime** using UE4SS no game files are modified or replaced.

The mod targets four engine objects that control player capacity:

| Object | Field |
|---|---|
| `SN2GameSession` | `MaxPlayers` |
| `UWEOnlineSessionSubsystem` | `MaxSessionPlayerCount` |
| `UWEHostSessionRequest` | `MaxPlayerCount` |
| `GameSession` | `MaxPlayers` |

### Runtime Patching Flow
Game starts
└─► Patch all Class Default Objects (CDOs)
└─► NotifyOnNewObject on UWEHostSessionRequest
└─► Patch MaxPlayerCount on creation and again on the next tick
└─► NotifyOnNewObject
└─► Patch new instances as they are created
└─► Single +1s CDO retry for engine warm-up edge cases

> All patches run on safe game-thread contexts to prevent crashes caused by
> Unreal Engine's garbage collector invalidating object references.

---

## Compatibility

| Component | Tested Version |
|---|---|
| Subnautica 2 | Early Access 2.0 - Tar Trek update
| UE4SS | 4.0.0 |
| Platform | Steam, Microsoft Store / Game Pass |

### Known Issues
- Stability beyond 9 players is unknown no data gathered yet
- Crashes or desyncs may occur at very high player counts (>9)
- Without the Voice add-on, each player only hears 3 other players in proximity voice chat (the game ships 3 voice slots) see the Voice add-on section below

---

## ✅ Stable (v1.2.1)

### What's New in v1.2.1
- Verified on Subnautica 2 EA 1.2 (Buddy System Hotfix 2)
- The host session request is now patched on its real field (`MaxPlayerCount`)
- SN2ModSettings support removed (the mod no longer exists) configuration is done in `config/settings.json`

### Features
- Raises the co-op cap from 4 → 16 (configurable up to 64)
- **Host only** clients do not need the mod installed
- Patches CDOs and live instances
- Retries CDO patching once after engine startup

### Requirements
- Subnautica 2 Early Access
- [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) 3.0.1

### Installation
1. Download the [latest release](https://github.com/Zeusfail/Too-Many-Divers/releases/latest) and extract it
2. Go to your UE4SS Mods folder:
   - **Steam:** `Subnautica2\Binaries\Win64\ue4ss\Mods\`
   - **Game Pass:** `Subnautica2\Binaries\WinGDK\ue4ss\Mods\`
3. Drop the `TooManyDivers` folder directly into `Mods\`
   > ⚠️ Do not nest it inside a subfolder
4. Confirm `enabled.txt` is present inside the folder
5. Launch the game the cap is now 16

### Configuration
Edit `TooManyDivers/config/settings.json`:
```json
{
  "MaxPlayers": 16
}
```
Valid range: **4 – 64** - restart the game after changing it.

---

## 🎙️ Voice add-on (v1.0.1)

### What's New in v1.0.1
- Fixed players staying muted for someone who joined a session that already had several players
- The extra slots are now added when the game starts, so every world loads with all 8 slots before any is assigned

### The problem
Proximity voice chat plays each remote player on a dedicated FMOD slot (event + VCA). The game only declares
**3 slots** (`player_01`, `player_03`, `player_04`), so every machine plays at most 3 remote voices: a 5th player
can join but nobody hears them, and they hear only 3 players.

### The fix
The game's FMOD banks contain **8 slots** (`player_00` → `player_07`). When the game starts, `TooManyDiversVoice`
adds the 5 unused ones to the voice chat settings (`UWEVoiceChatSettings.ProxChatAssets`). The game then creates
all 8 slots itself every time a world loads, before handing any of them to a player:

```
[TooManyDiversVoice] Voice settings: 3 -> 8 slots
[TooManyDiversVoice] Voice pool: 8 slots ready (voice for up to 9 players)
```

If the settings cannot be changed (after a game update, for example), the add-on falls back to adding the slots
during the game, as in v1.0.0.

### Installation
- **Every player** drops the `TooManyDiversVoice` folder into `Mods\` (same place as `TooManyDivers`)
- A player without it still only hears 3 others
- Works on its own: players who join a host need `TooManyDiversVoice` only, not `TooManyDivers`

### Configuration
Edit `TooManyDiversVoice/config/settings.json`:

| Setting | Default | Description |
|---|---|---|
| `Enabled` | `true` | Adds the extra voice slots |
| `MaxVoicePlayers` | `9` | Players who can hear each other (4 – 9, game default 4) |

Restart the game after changing it.

### Limits
- Voice for **9 players max** (8 remote slots). Players beyond the 9th have no in-game voice.
- Slots are verified in-game; not yet confirmed in a real 5+ player session feedback welcome.

---

## Networking Notes

Subnautica 2 uses **P2P networking** the host manages all connections.

- **Only the host needs `TooManyDivers`** confirmed by the community ✅
- For in-game voice chat with 5+ players, **every player needs `TooManyDiversVoice`** - each machine plays the other players' voices itself
- The host should have a **strong CPU and good internet**, especially beyond 8 players
- Tested stable up to 9 players beyond that, behavior is unknown

---

## Project Structure
TooManyDivers/
├── Scripts/
│   └── main.lua          # Entry point - loaded by UE4SS at startup
├── config/
│   └── settings.json     # Player cap configuration
└── enabled.txt           # Signals UE4SS to load this mod
TooManyDiversVoice/
├── Scripts/
│   └── main.lua          # Adds the missing proximity voice chat slots
├── config/
│   └── settings.json     # Enabled / MaxVoicePlayers
└── enabled.txt

---

## FAQ

**Does everyone need to install the mod?**
`TooManyDivers`: only the host. `TooManyDiversVoice`: every player, if you use the in-game voice chat with 5+ players. Groups that use Discord or no voice chat only need `TooManyDivers` on the host.

**Why is voice chat limited to 9 players?**
The game's audio banks only contain 8 voice slots (one per remote player). New slots cannot be created without Unknown Worlds' FMOD project. Players beyond the 9th can still join and play - they just have no in-game voice.

**Is it safe in solo?**
Yes the mod only affects multiplayer session limits and has no impact on solo play.

**Why do disconnects happen with many players?**
Subnautica 2 uses P2P networking. High player counts put strain on the host's CPU and connection. This is a game engine limitation, not a mod bug.

**Can I remove the mod mid-playthrough?**
Yes - delete the `TooManyDivers` (and `TooManyDiversVoice`) folder. No game files are modified.

---

## Limitations

- Network stability with high player counts depends on the game engine
- No guarantee of correct behavior beyond tested player counts

---

## Disclaimer

Unofficial community mod. Not affiliated with or endorsed by Unknown Worlds Entertainment.
Use at your own risk, particularly in multiplayer environments.

---

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for full history.

## License

Apache 2.0 see [LICENSE](LICENSE) for details.

---

## AI disclosure

[![AI assistance: level 2/5](https://img.shields.io/badge/AI_assistance-level_2%2F5-blue)](https://github.com/Zeusfail/Zeusfail/blob/main/AI-CHARTER.md)

Built with AI assistance (Qwen 3.6, level 2/5). The AI reviewed the code, added tests and robustness checks, and rewrote parts of it for readability; the original code and the Subnautica 2 data research are mine. 

Details: [AI transparency charter](https://github.com/Zeusfail/Zeusfail/blob/main/AI-CHARTER.md).

This Readme was rewritten by AI


---

## Contact & Support

💬 Discord `zeusfail`
☕ [Support the mod](https://buymeacoffee.com/zayla)
🔗 [Source Code](https://github.com/Zeusfail/Too-Many-Divers)

Made with love from French Polynesia 🌺