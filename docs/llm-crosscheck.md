# LLM-assisted cross-validation

The LLM is an assistant only. It is not a detector and has no input to `gate.py`.
Inputs: `evidence/<RUN_ID>/llm/task*-prompt.txt`. Ground truth computed by code, **never paste it into the LLM**: `task*-truth.json`.
Use a fresh chat without project context for each task, and save the full answer beside the prompt.

## Task 1: SBOM vs vulnerability report
| Field | Value |
|---|---|
| Provider / model / version | _fill in_ |
| Date | _fill in_ |
| Prompt file and SHA-256 | `llm/task1-juice-shop-prompt.txt`, _hash_ |
| Input evidence | `sbom/juice-shop.cdx.json`, `trivy/image-juice-shop.json` |
| LLM conclusion | _fill in_ |
| Independently verified conclusion | from `task1-juice-shop-truth.json` plus spot checks: _fill in_ |
| Disagreements | _list each, or "none found"_ |

Spot check one finding: `jq '.components[]|select(.name=="PKG")|.version' sbom/juice-shop.cdx.json`

## Task 2: over-strong correlation claim
| Field | Value |
|---|---|
| Provider / model / version | _fill in_ |
| Date | _fill in_ |
| Prompt file and SHA-256 | `llm/task2-prompt.txt`, _hash_ |
| Input evidence | correlation links L2 and L3 |
| LLM conclusion | _fill in_ |
| Independently verified conclusion | Not the same transaction (POST login vs GET product search). An IDS match does not show exploitation succeeded. Check in `pcap/http-requests.tsv`. |
| Disagreements | _fill in_ |
