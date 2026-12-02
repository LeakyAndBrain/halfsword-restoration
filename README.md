# Half Sword Restoration

Source review workspace for a Half Sword mod collection. The combat work restores blade-defense reactions, shouting, joint responses, body contact, and kicks. It also adjusts wrist stability and pacing in one-on-one Blossfechten. The source snapshot targets Steam build **26820056** and UE4SS.

## Source

| Area | Modules |
| --- | --- |
| Blade defense, shouting, and joint response | [Combat Restoration](modules/BrainCombatRestoration/Scripts) |
| Fencing and control | [Blossfechten](modules/BrainBlossfechten/Scripts), [Wrist Structure](modules/BrainWristStructure/Scripts), [Kick Damage](modules/BrainKickDamage/Scripts) |
| Arena behavior | [Disarm Drop](modules/BrainDisarmDrop/Scripts), [Willie Surrender](modules/BrainWillieSurrender/Scripts), [Nemesis Recovery](modules/BrainNemesisRecovery/Scripts), [Arena Cleanup](modules/BrainArenaCleanup/Scripts) |
| Purgatory and progression | [Purgatory Route](modules/BrainPurgatoryRoute/Scripts), [Cannibalism](modules/BrainCannibalism/Scripts) |
| Map integration helpers | [Map Audio](modules/BrainMapAudio/Scripts), [JM Lower Pit](modules/BrainJMLowerPit/Scripts) |
| Native body contact | [Build reference](reference/body-contact) |

The Lua modules use UE4SS and the installed game's Blueprint classes. Map helpers require the corresponding map packages. The Purgatory route was exercised alongside a separately built Blueprint override.

## Distribution status

This repository is a private source snapshot for review before a release decision. It contains authored source and build references. Steam game assets, mod dependencies, binary overrides, save data, and captures are excluded. There are no release packages or distribution license in this snapshot.
