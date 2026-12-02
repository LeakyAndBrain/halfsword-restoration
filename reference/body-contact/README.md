# Native body contact

The build reference shows the source transformation used in the 6.x-style body contact port for Steam build 26820056. It redirects a single branch of the current Willie Blueprint and restores a nonzero rigidity input using the current fall rates. It retains the normal contact gate and excludes self-held targets and lower-leg contacts from the extra rigidity.

`build-reference.ps1` documents the build used in the original workspace. It expects locally supplied baseline and rollback assets, helper scripts from the Purgatory builder, UAssetAPI, and repak. Those build inputs need to be made portable before the reference is suitable for a release build.
