# OP Items

Adds 34 deliberately overpowered craftable Luanti/Minetest items. Every craft recipe uses only:

- `group:stick`
- `group:tree` logs
- `group:wood` planks

When Minetest Game's creative inventory is active, these items also appear in a separate `OP Items` tab.

## Items

Recipe key: `S` = stick, `L` = log, `P` = plank, `_` = empty slot.

| Item | Ability | Recipe |
| --- | --- | --- |
| Diamond Wand | Turns a pointed block into a diamond block. | `L P S / P S P / S P L` |
| One-Shot Sword | Kills a punched entity in one hit. | `P L P / P L P / S S S` |
| Gravity Switcher | Cycles the player's gravity direction through up, north, south, east, west, and normal down. | `S P S / L S L / S P S` |
| Morning Wand | Sets the world time to morning. | `P L P / S S S / P L P` |
| Nuclear Bomb | Arms on placement and explodes after 5 seconds. | `L P L / P S P / L P L` |
| Singularity Pickaxe | Mines a 5x5x5 sphere and collects drops. | `L L L / P S P / S S S` |
| Blink Staff | Teleports the player up to 50 nodes toward their look direction. | `S P L / P L P / L P S` |
| Life Charm | Fully heals the player and grants short regeneration. | `P S P / L L L / P S P` |
| Invincibility Diamond | Can be eaten to become invincible for 10 seconds. | `L P L / S S S / L P L` |
| Storm Scepter | Calls a lightning strike with a small blast and heavy damage. | `S L S / P S P / S L S` |
| Chrono Orb | Freezes nearby non-player entities for 10 seconds. | `P L P / S P S / P L P` |
| Lumberstorm Axe | Harvests logs in a large area. | `L L P / L S P / P S S` |
| Throwable Exploding Frisbee | Throws a fast frisbee that explodes on impact. | `P P P / P S P / P P P` |
| Ore Bomb | Arms on placement and turns nearby blocks into random ores after 4 seconds. | `P L P / L S L / P L P` |
| Lucky Block Wand | Turns a pointed block into a Lucky Block, which gives 3 random OP tools when opened. | `L S P / S P S / P S L` |
| Steel-Gold Sapling | Grows into a tree with a solid steel block trunk and random ores instead of leaves. | `S L S / P L P / S P S` |
| Growth Bomb | Arms on placement and grows plants in a 50-node radius after 4 seconds. | `L P L / S P S / L P L` |
| Ocean Sponge Bomb | Arms on placement and removes water in a 40-node radius after 4 seconds. | `P P P / L S L / P P P` |
| Super Bonemeal Wand | Instantly grows plants in a 50-node radius and blooms extra grass, flowers, and mushrooms nearby. | `S L S / L P L / S L S` |
| Undo Crystal | Restores the last block-changing OP effect used by that player. | `P S P / S L S / P S P` |
| Thunder Armor | Activates 30 seconds of lightning retaliation when the player takes damage. | `L S L / P P P / L S L` |
| Meteor Staff | Calls down seven explosive meteor impacts near the target point. | `L L S / P S P / S L L` |
| Portal Apple | Teleports to spawn, then returns to the saved location on the next use. | `S P S / P L P / S P S` |
| Clone Wand | Copies the pointed block into a 5x5x5 cube. | `P S L / S L S / L S P` |
| Auto-Builder Hammer | Instantly builds a compact wooden house at the clicked spot. | `L L P / L S P / S S P` |
| Remote TNT | Places linked TNT charges; use a Remote TNT stack to detonate all linked charges. | `L P L / P L P / L S L` |
| Superfruit Sapling | Grows a tree with blue Superfruit; eating Superfruit grants jump boost, regeneration, and flying. | `S P S / P L P / L P L` |
| Superspeed Boots | Wearable boots that give super speed through 3d_armor, or a timed speed boost without it. | `S P S / L _ L / P _ P` |
| Throwable Line Pickaxe | Throws a pickaxe that mines a straight 20-block line on impact. | `L L L / P S P / P S P` |
| Pocket Leggings | Wearable leggings that expand the player's inventory and add a Pockets page when available. | `L L L / P _ P / S _ S` |
| Superman Chestplate | Grants invincibility and jump boost while worn; using it also creates flames where you click. | `L P L / P L P / S P S` |
| Thor Hammer | Launches you skyward, grants impact invincibility, and creates a huge shallow crater when you land. | `L L P / L S P / S S S` |
| Flamethrower | Sprays a stream of fire ahead of you and ignites nearby blocks along its path. | `P P S / L S P / S P _` |
| Phase Bar | Edible bar that lets you travel through blocks for a short time. | `P P P / S L S / P P P` |

Protected areas are respected by block-changing and area-destruction effects.

## Server Performance Tuning

For multiplayer servers, these `minetest.conf` settings can reduce lag spikes from large OP effects:

- `op_items_job_nodes_per_step` (default `900`): total OP node edits processed each server step.
- `op_items_job_chunk_size` (default `220`): per-job slice size before rotating to the next queued job.
- `op_items_max_queued_jobs` (default `24`): max queued OP jobs at once.
- `op_items_particles_scale` (default `0.35`): scales OP particle counts from `0.05` to `1.0`.
- `op_items_particles_cap` (default `180`): hard cap for any single particle spawner.
