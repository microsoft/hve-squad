---
bump: minor
type: Changed
---

- **HVE Core moved its shipped agents, skills, instructions, and extensions into focused plugin directories.** HVE Squad now inventories both legacy and focused plugin paths for cast checks and APM installs, while PR validation independently verifies same-repository pin moves and the plugin builder is regression-tested against the new layout. The Squad cast is unchanged and the HVE Core pin moves to `6ea1a7e3e6bc83a985006df5bf2696972bb61bd3`.
