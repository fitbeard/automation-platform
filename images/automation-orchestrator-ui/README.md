# automation-orchestrator-ui

Builds the Automation Orchestrator UI (`Syntara`, Apache-2.0) from the public `syntara-orchestration/syntara` monorepo with `BRANDING=false`.

## Debranding & Customization (`debrand/`)

`build.sh` runs `debrand/debrand.py` against the cloned upstream tree before `docker build`:

- Overwrites the platform integration icon with `debrand/ap-icon.svg` (aligned with `images/gateway/debrand/community-icon.svg`) and updates `ProviderIcon.tsx` to use the same icon
- Replaces user-facing integration display strings using `AP_NAME` (default `Automation Platform`) and `AP_SHORT_NAME` (default `AP`) while preserving all backend API/DB lookup keys
- Removes the vendor-branded LLM provider option from the UI dropdown (`OpenAI` and `Custom` remain, covering all OpenAI-compatible endpoints)
- Strips vendor OCI `LABEL` blocks from the cloned `Containerfile`

## Usage

```bash
# Local single-arch build
./build.sh --platform linux/arm64 --no-cache

# Multi-arch push with custom integration display name
AP_NAME="Automation Platform" AP_SHORT_NAME="AP" ./build.sh --push --no-cache
```
