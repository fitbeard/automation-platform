#!/usr/bin/env python3
"""Debrand Automation Platform icons and user-facing names in Syntara UI.

Follows the automation-platform debrand pattern (see images/gateway/build.sh):
  - Derives the upstream product name and acronym dynamically from the extracted
    asset SVG <title> before replacing it with the community icon.
  - Swaps the PatternFly tower icon in ProviderIcon.tsx for the community icon.
  - Replaces user-facing display labels with --name / --short-name using
    anchored replacements so upstream drift fails loudly, while preserving all
    API enums, JSON keys, URL paths, and backend DB credential-type lookup keys.
  - Structurally drops the non-standard vendor LLM provider option from UI
    forms while keeping OpenAI and Custom intact.

Usage:
  python3 debrand.py <frontend_root> <icon_svg_path> [--name "Automation Platform"] [--short-name "AP"]
"""

from __future__ import annotations

import argparse
import pathlib
import re
import shutil
import sys


def indef(phrase: str) -> str:
    """Return 'an <phrase>' or 'a <phrase>' based on initial letter."""
    article = "an" if phrase and phrase[0].lower() in "aeiou" else "a"
    return f"{article} {phrase}"


def replace_exact(path: pathlib.Path, replacements: list[tuple[str, str]]) -> int:
    text = path.read_text(encoding="utf-8")
    total = 0
    for old, new in replacements:
        count = text.count(old)
        if count == 0:
            raise SystemExit(
                f"ERROR: debrand anchor not found in {path}:\n  expected: {old!r}\n"
                "Upstream may have refactored — update debrand/debrand.py."
            )
        text = text.replace(old, new)
        total += count
    path.write_text(text, encoding="utf-8")
    return total


def replace_regex_once(path: pathlib.Path, pattern: str, repl: str, desc: str) -> int:
    text = path.read_text(encoding="utf-8")
    new_text, count = re.subn(pattern, repl, text)
    if count != 1:
        raise SystemExit(
            f"ERROR: structural debrand rule ({desc}) matched {count} times in {path} (expected 1).\n"
            "Upstream may have refactored — update debrand/debrand.py."
        )
    path.write_text(new_text, encoding="utf-8")
    return count


def derive_brand_tokens(svg_path: pathlib.Path) -> tuple[str, str, str, str, str]:
    """Extract (brand_full, brand_word, brand_short, brand_short_lower, brand_enum)
    from the upstream icon SVG <title> before overwriting it."""
    svg_text = svg_path.read_text(encoding="utf-8")
    m = re.search(r"<title>[^<]*?\b([A-Z][a-z]+ Automation Platform)\s+icon</title>", svg_text)
    if not m:
        raise SystemExit(
            f"ERROR: could not derive upstream product title from {svg_path}"
        )
    brand_full = m.group(1)
    words = brand_full.split()
    brand_word = words[0].lower()
    brand_short = "".join(w[0].upper() for w in words)
    brand_short_lower = brand_short.lower()
    brand_enum = brand_full.upper().replace(" ", "_")
    return brand_full, brand_word, brand_short, brand_short_lower, brand_enum


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("frontend_root", type=pathlib.Path)
    ap.add_argument("icon_svg", type=pathlib.Path)
    ap.add_argument("--name", default="Automation Platform")
    ap.add_argument("--short-name", default="AP")
    args = ap.parse_args()

    fe = args.frontend_root
    ui = fe / "packages" / "syntara-ui" / "src"
    contracts = fe / "packages" / "syntara-contracts" / "src"
    name = args.name
    short = args.short_name
    short_lower = short.lower()

    # 1. Locate upstream icon asset, derive brand tokens, then overwrite in-place
    #    (keeps all ?react imports intact).
    svg_matches = sorted((ui / "assets").glob("*-automation-platform.svg"))
    if len(svg_matches) != 1:
        raise SystemExit(
            f"ERROR: expected 1 *-automation-platform.svg in {ui / 'assets'}, found {len(svg_matches)}"
        )
    target_svg = svg_matches[0]
    brand_full, brand_word, brand_short, brand_short_lower, brand_enum = derive_brand_tokens(target_svg)

    shutil.copyfile(args.icon_svg, target_svg)
    svg_text = target_svg.read_text(encoding="utf-8")
    if "<title>" in svg_text:
        svg_text = re.sub(r"<title>[^<]*</title>", f"<title>{name} icon</title>", svg_text, count=1)
        target_svg.write_text(svg_text, encoding="utf-8")

    # 2. ProviderIcon.tsx — swap upstream PatternFly icon for the community SVG
    #    and match the configured product name in addition to legacy tokens.
    provider_icon = ui / "components" / "ProviderIcon.tsx"
    total_replacements = 0
    total_replacements += replace_regex_once(
        provider_icon,
        r"import \{ (\w+Icon), GlobeIcon \} from '@patternfly/react-icons'",
        "import { GlobeIcon } from '@patternfly/react-icons'\n\n"
        f"import ApIcon from '../assets/{target_svg.name}?react'",
        "swap ProviderIcon import",
    )
    total_replacements += replace_exact(
        provider_icon,
        [
            (
                f"if (lower.includes('{brand_word}') || lower.includes('{brand_short_lower}')) return '{brand_word}'",
                f"if (lower.includes('{name.lower()}') || lower.includes('{short_lower}') || lower.includes('{brand_word}') || lower.includes('{brand_short_lower}')) return '{brand_word}'",
            ),
        ],
    )
    total_replacements += replace_regex_once(
        provider_icon,
        r"return <\w+Icon style=\{iconStyle\} />",
        "return <ApIcon style={{ ...iconStyle, width: '1em', height: '1em', verticalAlign: '-0.125em' }} aria-hidden=\"true\" />",
        "swap ProviderIcon JSX element",
    )

    # 3. User-facing display labels (explicitly preserving DB/API keys such as
    #    CREDENTIAL_TYPES_BY_INTEGRATION and compatibleTypeNames).
    edits: list[tuple[pathlib.Path, list[tuple[str, str]]]] = [
        (
            ui / "utils" / "apiErrors.ts",
            [
                (
                    f"{brand_short}_CONNECTION_ERROR: '{brand_short} Connection Error'",
                    f"{brand_short}_CONNECTION_ERROR: '{short} Connection Error'",
                ),
                (
                    f"{brand_short}_AUTHENTICATION_ERROR: '{brand_short} Authentication Failed'",
                    f"{brand_short}_AUTHENTICATION_ERROR: '{short} Authentication Failed'",
                ),
                (
                    f"{brand_short}_SETUP_ERROR: '{brand_short} Setup Error'",
                    f"{brand_short}_SETUP_ERROR: '{short} Setup Error'",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "EditIntegrationForm.tsx",
            [
                (
                    f"verify the connection to the {brand_full}.",
                    f"verify the connection to {name}.",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "IntegrationDialogs.tsx",
            [
                (
                    f"connect to {brand_full}.",
                    f"connect to {name}.",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "integrationFilters.ts",
            [
                # Intentionally preserves CREDENTIAL_TYPES_BY_INTEGRATION which maps
                # to the backend DB credential_types.name lookup key.
                (
                    f"[IntegrationTypeEnum.{brand_enum}]: '{brand_full}',",
                    f"[IntegrationTypeEnum.{brand_enum}]: '{name}',",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "form" / "CredentialStep.tsx",
            [
                (
                    f"verify that the {brand_full} is reachable",
                    f"verify that {name} is reachable",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "form" / "integrationFormSchema.ts",
            [
                (f"'{brand_short} URL is required'", f"'{short} URL is required'"),
                (
                    f"{{ value: IntegrationTypeEnum.{brand_enum}, label: '{brand_full}' }}",
                    f"{{ value: IntegrationTypeEnum.{brand_enum}, label: '{name}' }}",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "form" / "IntegrationDetailsStep.tsx",
            [
                (
                    f"'e.g. https://{brand_short_lower}.example.com'",
                    f"'e.g. https://{short_lower}.example.com'",
                ),
            ],
        ),
        (
            ui / "routes" / "workflows" / "canvas" / "CanvasLegend.tsx",
            [
                (f"label: '{brand_short} execution',", f"label: '{short} execution',"),
            ],
        ),
        (
            ui / "routes" / "workflows" / "canvas" / "nodes" / "renderStepIcon.tsx",
            [
                # Keep original full icon scales, and nudge `list` up by -2px so the
                # icon is vertically centered with the step card Title (upstream
                # `display: block` + `offsetY: 0` left the icon ~2px below the title).
                (
                    "  list: { size: 'xl', iconSize: 'xl', customIconScale: 1.5, customIconOffsetY: 0 },\n"
                    "  header: { size: 'xl', iconSize: 'xl', customIconScale: 1.8, customIconOffsetY: 1 },",
                    "  list: { size: 'xl', iconSize: 'xl', customIconScale: 1.5, customIconOffsetY: -2 },\n"
                    "  header: { size: 'xl', iconSize: 'xl', customIconScale: 1.8, customIconOffsetY: 0 },",
                ),
            ],
        ),
        (
            ui / "routes" / "workflows" / "canvas" / "nodes" / "stepMetadata.ts",
            [
                (f"label: '{brand_short} Job'", f"label: '{short} Job'"),
                (f"label: '{brand_short} Workflow'", f"label: '{short} Workflow'"),
            ],
        ),
        (
            ui / "routes" / "executions" / "StepExecutionDetailsPanel.tsx",
            [
                (f"View job in {brand_short} ", f"View job in {short} "),
            ],
        ),
        (
            ui / "routes" / "builder" / "ExecutionActivityTable.tsx",
            [
                (f"View job in {brand_short} ", f"View job in {short} "),
                (f'dataLabel="{brand_short} Job"', f'dataLabel="{short} Job"'),
                (f'aria-label="{brand_short} job link"', f'aria-label="{short} job link"'),
            ],
        ),
        (
            ui / "routes" / "builder" / "utils" / "validation" / "rules" / "validateMinimumWorkflow.ts",
            [
                (f"or {brand_short} Job)", f"or {short} Job)"),
            ],
        ),
        (
            ui / "routes" / "builder" / "components" / f"{brand_short}CredentialStatus.tsx",
            [
                # Intentionally preserves compatibleTypeNames which filters backend DB credential_types.name.
                (f"{brand_short} credential not configured", f"{short} credential not configured"),
            ],
        ),
        (
            ui / "routes" / "builder" / "components" / f"{brand_short}IntegrationSelector.tsx",
            [
                (
                    f'placeholder="Select an {brand_full} integration"',
                    f'placeholder="Select {indef(name)} integration"',
                ),
                (f"No {brand_short} integrations configured", f"No {short} integrations configured"),
                (
                    f'integrationLabel="an {brand_short} integration"',
                    f'integrationLabel="{indef(short)} integration"',
                ),
            ],
        ),
        (
            ui / "routes" / "builder" / "registry" / "steps" / f"register{brand_short}Step.ts",
            [
                (f"label: '{brand_short} Execution',", f"label: '{short} Execution',"),
                (
                    f"description: 'Execute {brand_full} jobs and workflows',",
                    f"description: 'Execute {name} jobs and workflows',",
                ),
                (
                    f"keywords: ['{brand_word}', '{brand_short_lower}', 'workflow', 'playbook', 'job', 'template'],",
                    f"keywords: ['{short_lower}', 'automation', '{brand_word}', '{brand_short_lower}', 'workflow', 'playbook', 'job', 'template'],",
                ),
                (
                    f"selectionTitle: 'Select an {brand_short} execution step type',",
                    f"selectionTitle: 'Select {indef(short)} execution step type',",
                ),
                (f"label: 'Launch {brand_short} job template',", f"label: 'Launch {short} job template',"),
                (f"formTitle: 'Configure {brand_short} Job Template',", f"formTitle: 'Configure {short} Job Template',"),
                (f"label: 'Launch {brand_short} workflow template',", f"label: 'Launch {short} workflow template',"),
                (f"formTitle: 'Configure {brand_short} Workflow Template',", f"formTitle: 'Configure {short} Workflow Template',"),
                (f"label: '{brand_short} Job Template',", f"label: '{short} Job Template',"),
                (f"label: '{brand_short} Workflow Template',", f"label: '{short} Workflow Template',"),
                (f"'Invalid {brand_short} execution type'", f"'Invalid {short} execution type'"),
                (f"'Failed to add {brand_short} step'", f"'Failed to add {short} step'"),
            ],
        ),
        (
            ui / "routes" / "builder" / "step-forms" / f"{brand_short}ResourcePickers.tsx",
            [
                (
                    f'hint="{brand_short} organization to browse resources from"',
                    f'hint="{short} organization to browse resources from"',
                ),
                (
                    f'hint="{brand_short} job template to launch"',
                    f'hint="{short} job template to launch"',
                ),
                (f"View job template in {brand_short}", f"View job template in {short}"),
            ],
        ),
        (
            ui / "routes" / "builder" / "step-forms" / f"{brand_short}WorkflowTemplateResourcePickers.tsx",
            [
                (
                    f'hint="{brand_short} organization to browse resources from"',
                    f'hint="{short} organization to browse resources from"',
                ),
                (
                    f'hint="{brand_short} workflow template to launch"',
                    f'hint="{short} workflow template to launch"',
                ),
                (f"View workflow template in {brand_short}", f"View workflow template in {short}"),
            ],
        ),
        (
            ui / "routes" / "builder" / "step-forms" / "shared" / f"{brand_short}ErrorAlert.tsx",
            [
                (
                    f'title="Failed to load {brand_short} resources"',
                    f'title="Failed to load {short} resources"',
                ),
            ],
        ),
        (
            ui / "routes" / "builder" / "step-forms" / "shared" / "stepFieldHelpText.ts",
            [
                (
                    f"HTTP request, {brand_short} job template, and {brand_short} workflow template steps.",
                    f"HTTP request, {short} job template, and {short} workflow template steps.",
                ),
                (f"external systems like {brand_full} or", f"external systems like {name} or"),
                (f"Select the {brand_full} organization", f"Select the {name} organization"),
                (f"Select the {brand_short} job template to launch", f"Select the {short} job template to launch"),
                (f"filter job runs in {brand_short}.", f"filter job runs in {short}."),
                (f"determine which {brand_short} execution nodes", f"determine which {short} execution nodes"),
                (f"Select the {brand_short} workflow template to launch", f"Select the {short} workflow template to launch"),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "IdentityProvidersPageToolbar.tsx",
            [
                (f"Add {brand_full}", f"Add {name}"),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "IdentityProvidersTab.tsx",
            [
                (f"Add {brand_full}", f"Add {name}"),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "identity-providers" / f"{brand_short}SetupModal.tsx",
            [
                (
                    f"Authenticate with a pre-generated token from {brand_full}",
                    f"Authenticate with a pre-generated token from {name}",
                ),
                (
                    f"Authenticate with a local {brand_full} admin username and password",
                    f"Authenticate with a local {name} admin username and password",
                ),
                (
                    f"title: '{brand_full} identity provider created'",
                    f"title: '{name} identity provider created'",
                ),
                (
                    f"title: 'Failed to add {brand_full}'",
                    f"title: 'Failed to add {name}'",
                ),
                (
                    f'title="Add {brand_full} as a provider"',
                    f'title="Add {name} as a provider"',
                ),
                (
                    f'label="{brand_full} URL"',
                    f'label="{name} URL"',
                ),
                (
                    f'placeholder="https://{brand_short_lower}.example.com"',
                    f'placeholder="https://{short_lower}.example.com"',
                ),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "identity-providers" / "IdentityProviderDetail.tsx",
            [
                (f'label="{brand_short} role mapping"', f'label="{short} role mapping"'),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "identity-providers" / "IdentityProviderFormFields.tsx",
            [
                (
                    f'label="Map {brand_short} system roles to groups"',
                    f'label="Map {short} system roles to groups"',
                ),
                (
                    f'hint="Map {brand_short} system roles ',
                    f'hint="Map {short} system roles ',
                ),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "identity-providers" / f"{brand_short_lower}SetupSchema.ts",
            [
                (f"'{brand_full} URL is required'", f"'{name} URL is required'"),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "identity-providers" / "idpTypePresets.ts",
            [
                (f"label: '{brand_full}',", f"label: '{name}',"),
            ],
        ),
        (
            contracts / "node-output-schemas.ts",
            [
                (f"description: '{brand_full} job ID'", f"description: '{name} job ID'"),
                (
                    f"description: 'URL to view job in {brand_full} UI'",
                    f"description: 'URL to view job in {name} UI'",
                ),
                (
                    f"description: '{brand_full} workflow job ID'",
                    f"description: '{name} workflow job ID'",
                ),
                (
                    f"description: 'URL to view workflow job in {brand_full} UI'",
                    f"description: 'URL to view workflow job in {name} UI'",
                ),
            ],
        ),
    ]

    for path, reps in edits:
        total_replacements += replace_exact(path, reps)

    # 4. Drop vendor-branded LLM provider option from UI form & filter labels
    #    structurally (matches non-standard provider hint without embedding vendor
    #    literals). Backend API enum remains intact; OpenAI + Custom cover all
    #    OpenAI-compatible endpoints identically.
    form_schema = ui / "routes" / "configuration" / "integrations" / "form" / "integrationFormSchema.ts"
    total_replacements += replace_regex_once(
        form_schema,
        r"(case IntegrationTypeEnum\.LLM_PROVIDER:\n\s*return \{\n\s*integration_type: 'llm_provider' as const,\n\s*provider_hint: LLMProviderHintEnum\.)(?!OPENAI\b|CUSTOM\b)[A-Z0-9_]+(,)",
        r"\1OPENAI\2",
        "default LLM provider_hint -> OPENAI",
    )
    total_replacements += replace_regex_once(
        form_schema,
        r"(export const PROVIDER_HINT_OPTIONS = \[\n)\s*\{ value: LLMProviderHintEnum\.(?!OPENAI\b|CUSTOM\b)[A-Z0-9_]+, label: '[^']+' \},\n",
        r"\1",
        "remove vendor entry from PROVIDER_HINT_OPTIONS",
    )
    filters_file = ui / "routes" / "configuration" / "integrations" / "integrationFilters.ts"
    total_replacements += replace_regex_once(
        filters_file,
        r"(\[LLMProviderHintEnum\.(?!OPENAI\b|ANTHROPIC\b|GEMINI\b|CUSTOM\b)[A-Z0-9_]+\]:\s*)'[^']+'",
        r"\1'Custom'",
        "normalize vendor label in PROVIDER_HINT_LABELS -> Custom",
    )

    # 5. Relabel Execution Plane UI-only infrastructure brand -> Kubernetes
    #    (the Execution Plane worker manager uses standard vanilla Kubernetes
    #    APIs; API enum values remain intact). Derive the upstream brand token
    #    dynamically from IntegrationDetailsStep.tsx so zero vendor literals
    #    live in this script.
    details_step = ui / "routes" / "configuration" / "integrations" / "form" / "IntegrationDetailsStep.tsx"
    details_text = details_step.read_text(encoding="utf-8")
    m_infra = re.search(r'<Content id="infrastructure-type">([A-Za-z]+)</Content>', details_text)
    if not m_infra:
        raise SystemExit(
            f"ERROR: could not derive infrastructure display label from {details_step}"
        )
    infra_brand = m_infra.group(1)

    total_replacements += replace_regex_once(
        details_step,
        r"namePlaceholder: '[a-z]+-us-east-prod'",
        "namePlaceholder: 'k8s-us-east-prod'",
        "normalize execution-plane integration name placeholder",
    )
    create_target_fields = ui / "routes" / "execution-plane" / "CreateExecutionTargetFields.tsx"
    total_replacements += replace_regex_once(
        create_target_fields,
        r'placeholder="[a-z]+-execution"',
        'placeholder="execution-plane"',
        "normalize execution-plane namespace placeholder",
    )

    infra_edits: list[tuple[pathlib.Path, list[tuple[str, str]]]] = [
        (
            ui / "routes" / "configuration" / "integrations" / "EditIntegrationForm.tsx",
            [
                (
                    f'<SynDetail label="Infrastructure type">{infra_brand}</SynDetail>',
                    '<SynDetail label="Infrastructure type">Kubernetes</SynDetail>',
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "editIntegrationFormSchema.ts",
            [
                (f"message: '{infra_brand} requires HTTPS'", "message: 'Kubernetes requires HTTPS'"),
                (
                    f"message: '{infra_brand} requires TLS verification'",
                    "message: 'Kubernetes requires TLS verification'",
                ),
            ],
        ),
        (
            details_step,
            [
                (
                    f'<Content id="infrastructure-type">{infra_brand}</Content>',
                    '<Content id="infrastructure-type">Kubernetes</Content>',
                ),
            ],
        ),
        (
            form_schema,
            [
                (
                    f"message: '{infra_brand} requires TLS verification'",
                    "message: 'Kubernetes requires TLS verification'",
                ),
                (f"message: '{infra_brand} requires HTTPS'", "message: 'Kubernetes requires HTTPS'"),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "integrationFieldHelpText.ts",
            [
                (f"'{infra_brand}/Kubernetes API server URL", "'Kubernetes API server URL"),
                (f"access to the {infra_brand} cluster.", "access to the Kubernetes cluster."),
            ],
        ),
        (
            create_target_fields,
            [
                (f'label="{infra_brand} Cluster"', 'label="Kubernetes Cluster"'),
                (f"eligible {infra_brand} workers.", "eligible Kubernetes workers."),
                (f'label="{infra_brand} node selector"', 'label="Kubernetes node selector"'),
            ],
        ),
        (
            ui / "routes" / "execution-plane" / "ExecutionPlane.tsx",
            [
                (f"{infra_brand} Cluster", "Kubernetes Cluster"),
                (f"{infra_brand} node selector", "Kubernetes node selector"),
            ],
        ),
        (
            ui / "routes" / "execution-plane" / "ExecutionPlaneEmptyState.tsx",
            [
                (f"installed {infra_brand} cluster.", "installed Kubernetes cluster."),
            ],
        ),
        (
            ui / "routes" / "execution-plane" / "ExecutionTargetDetail.tsx",
            [
                (f'label="{infra_brand} Cluster"', 'label="Kubernetes Cluster"'),
                (f'label="{infra_brand} node selector"', 'label="Kubernetes node selector"'),
            ],
        ),
        (
            ui / "routes" / "execution-plane" / "executionPlaneTableColumns.ts",
            [
                (f"label: '{infra_brand} Cluster'", "label: 'Kubernetes Cluster'"),
                (f"label: '{infra_brand} node selector'", "label: 'Kubernetes node selector'"),
            ],
        ),
        (
            ui / "routes" / "execution-plane" / "executionTargetFieldHelp.tsx",
            [
                (f"tell {infra_brand} which worker nodes", "tell Kubernetes which worker nodes"),
                (f"labels on {infra_brand} worker nodes", "labels on Kubernetes worker nodes"),
                (
                    f"createFieldHelp('{infra_brand} node selector'",
                    "createFieldHelp('Kubernetes node selector'",
                ),
            ],
        ),
    ]

    for path, reps in infra_edits:
        total_replacements += replace_exact(path, reps)

    print(
        f"Debranded icon + ProviderIcon + {len(edits) + len(infra_edits)} files "
        f"({total_replacements} replacements) -> name={name!r}, short={short!r}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
