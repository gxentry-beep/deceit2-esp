# Deceit 2 ESP

Chams + player tags + ground item ESP for Deceit 2.

## Load

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/gxentry-beep/deceit2-esp/main/deceit2_esp.lua"))()
```

## What it does

- **Player chams** — full-body Highlight through walls. Innocent = white, infected = red.
- **Name tags** — display name, distance, health bar, optional tracers.
- **Item ESP** — medkits and ammo boxes on the ground, label with distance, ammo count when exposed.
- **Blood bag chams (passive, always on)** — every blood bag stand that still holds a bag glows crimson (chams only, no text) inside range. When a bag is drunk, the drinker glows green for 3 seconds and is then marked infected (stays red until the round ends). Drinker identification: only a player with the game's `HandsBusy` flag raised is picked; with no flag, the drinker is only marked when exactly one player is within reach of that stand — ambiguous crowds are skipped instead of guessed.
- **Instant prompts (passive, always on)** — `HoldDuration` is zeroed on every ProximityPrompt within reach, so E is a tap instead of a hold. Client-side property only, the prompt still fires natively.
- **Fullbright (toggle)** — client-side Lighting override (`Brightness`, ambient, fog, clock, atmosphere) enforced every frame so the blackout/darkness phases read as daylight. Originals snapshotted and restored on toggle-off or unload.
- **Silent Aim + Manipulation (tab)** — FOV circle in the middle of the screen; the player nearest to the crosshair inside the circle is the lock and their chams turn blue. A getgenv-state `__namecall` hook (raw metatable + `newcclosure`, nothing captured as upvalues) rewrites `Shoot:FireServer` claims (`humans`, `parts`, `points` + aim cframe) to the locked target — camera never moves. The aim point is the first **visible** body part: head if exposed, else the exposed limb nearest the crosshair (wall-edge peeks still land). Shot feedback: a beam is drawn muzzle → redirect point, and a crosshair hitmark shows when the redirect will land. If nothing of the target is exposed the shot is marked **MANIPULATED** under the circle (server blocks fully occluded shots). Toggles: Silent Aim, Manipulation (Walls), FOV slider 30–600, Target Color. Unload flips the hook to dead passthrough.
- **UI** — ZyronX library (`ui/ZyronX.lua`), loaded from this repo so the main script stays small.

## Infected detection

The server never sends the infected list to innocents, so red comes from the signals that do replicate:

- character attribute `Transformed` (monster form — the game's own reveal)
- player attribute `CanTransform` (infected standing at full blood bags)
- the game's own `InfectedHighlight` child (infected teammates, when you are infected)
- incoming `AssignRoles` payload (infected list when you are infected yourself)

When re-executed, the previous build is unloaded first. `RightShift` or the Settings button unloads everything (UI, chams, drawings, connections).
