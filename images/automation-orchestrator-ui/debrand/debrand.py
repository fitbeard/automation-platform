#!/usr/bin/env python3
"""Debrand Automation Platform icons and user-facing names in Syntara UI.

Follows the automation-platform debrand pattern (see images/gateway/build.sh):
  - Overwrites src/assets/ansible-automation-platform.svg in-place with the
    community AP icon (matching images/gateway/debrand/community-icon.svg)
  - Replaces AnsibleTowerIcon in ProviderIcon.tsx with the same community AP icon
  - Replaces user-facing display labels ("Ansible Automation Platform" -> AP_NAME,
    "AAP" -> AP_SHORT_NAME) using anchored exact replacements so upstream drift
    fails loudly, while preserving all API enums, JSON keys, URL paths, and
    backend DB credential-type lookup keys.

Usage:
  python3 debrand.py <frontend_root> <icon_svg_path> [--name "Automation Platform"] [--short-name "AP"]
"""

from __future__ import annotations

import argparse
import pathlib
import re
import shutil
import sys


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

    # 1. Overwrite icon asset in-place (keeps all ?react imports intact)
    target_svg = ui / "assets" / "ansible-automation-platform.svg"
    if not target_svg.is_file():
        raise SystemExit(f"ERROR: missing target icon {target_svg}")
    shutil.copyfile(args.icon_svg, target_svg)
    # Keep SVG <title> aligned with configured --name
    svg_text = target_svg.read_text(encoding="utf-8")
    if "<title>" in svg_text:
        svg_text = re.sub(r"<title>[^<]*</title>", f"<title>{name} icon</title>", svg_text, count=1)
        target_svg.write_text(svg_text, encoding="utf-8")

    # 2. ProviderIcon.tsx — swap AnsibleTowerIcon for our community AP SVG icon
    #    and match the configured product name in addition to legacy names.
    replace_exact(
        ui / "components" / "ProviderIcon.tsx",
        [
            (
                "import { AnsibleTowerIcon, GlobeIcon } from '@patternfly/react-icons'",
                "import { GlobeIcon } from '@patternfly/react-icons'\n\n"
                "import ApIcon from '../assets/ansible-automation-platform.svg?react'",
            ),
            (
                "if (lower.includes('ansible') || lower.includes('aap')) return 'ansible'",
                f"if (lower.includes('{name.lower()}') || lower.includes('ansible') || lower.includes('aap')) return 'ansible'",
            ),
            (
                "return <AnsibleTowerIcon style={iconStyle} />",
                "return <ApIcon style={{ ...iconStyle, width: '1em', height: '1em', verticalAlign: '-0.125em' }} aria-hidden=\"true\" />",
            ),
        ],
    )

    # 3. User-facing display labels (explicitly preserving DB/API keys such as
    #    CREDENTIAL_TYPES_BY_INTEGRATION and compatibleTypeNames).
    edits: list[tuple[pathlib.Path, list[tuple[str, str]]]] = [
        (
            ui / "utils" / "apiErrors.ts",
            [
                ("AAP_CONNECTION_ERROR: 'AAP Connection Error'", f"AAP_CONNECTION_ERROR: '{short} Connection Error'"),
                ("AAP_AUTHENTICATION_ERROR: 'AAP Authentication Failed'", f"AAP_AUTHENTICATION_ERROR: '{short} Authentication Failed'"),
                ("AAP_SETUP_ERROR: 'AAP Setup Error'", f"AAP_SETUP_ERROR: '{short} Setup Error'"),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "EditIntegrationForm.tsx",
            [
                (
                    "verify the connection to the Ansible Automation Platform.",
                    f"verify the connection to {name}.",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "IntegrationDialogs.tsx",
            [
                (
                    "connect to Ansible Automation Platform.",
                    f"connect to {name}.",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "integrationFilters.ts",
            [
                # Note: intentionally does NOT touch CREDENTIAL_TYPES_BY_INTEGRATION
                # which maps to the backend DB credential_types.name lookup key.
                (
                    "[IntegrationTypeEnum.ANSIBLE_AUTOMATION_PLATFORM]: 'Ansible Automation Platform',",
                    f"[IntegrationTypeEnum.ANSIBLE_AUTOMATION_PLATFORM]: '{name}',",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "form" / "CredentialStep.tsx",
            [
                (
                    "verify that the Ansible Automation Platform is reachable",
                    f"verify that {name} is reachable",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "form" / "integrationFormSchema.ts",
            [
                ("'AAP URL is required'", f"'{short} URL is required'"),
                (
                    "{ value: IntegrationTypeEnum.ANSIBLE_AUTOMATION_PLATFORM, label: 'Ansible Automation Platform' }",
                    f"{{ value: IntegrationTypeEnum.ANSIBLE_AUTOMATION_PLATFORM, label: '{name}' }}",
                ),
            ],
        ),
        (
            ui / "routes" / "configuration" / "integrations" / "form" / "IntegrationDetailsStep.tsx",
            [
                ("'e.g. https://aap.example.com'", f"'e.g. https://{short_lower}.example.com'"),
            ],
        ),
        (
            ui / "routes" / "configuration" / "credentials" / "form" / "CredentialTypeHelp.tsx",
            [
                (
                    "<strong>Ansible Automation Platform</strong> &ndash; For AAP API access",
                    f"<strong>{name}</strong> &ndash; For {short} API access",
                ),
            ],
        ),
        (
            ui / "routes" / "documentation" / "glossary" / "useGlossaryTerms.tsx",
            [
                ("term: 'Ansible Automation Platform',", f"term: '{name}',"),
                (
                    "'Ansible Automation Platform is an enterprise framework",
                    f"'{name} is an enterprise framework",
                ),
            ],
        ),
        (
            ui / "routes" / "workflows" / "canvas" / "CanvasLegend.tsx",
            [
                ("label: 'AAP execution',", f"label: '{short} execution',"),
            ],
        ),
        (
            ui / "routes" / "workflows" / "canvas" / "nodes" / "renderStepIcon.tsx",
            [
                # Keep original full brand scales, and nudge `list` up by -2px so the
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
                ("label: 'AAP Job'", f"label: '{short} Job'"),
                ("label: 'AAP Workflow'", f"label: '{short} Workflow'"),
            ],
        ),
        (
            ui / "routes" / "executions" / "StepExecutionDetailsPanel.tsx",
            [
                ("View job in AAP ", f"View job in {short} "),
            ],
        ),
        (
            ui / "routes" / "builder" / "ExecutionActivityTable.tsx",
            [
                ("View job in AAP ", f"View job in {short} "),
                ('dataLabel="AAP Job"', f'dataLabel="{short} Job"'),
                ('aria-label="AAP job link"', f'aria-label="{short} job link"'),
            ],
        ),
        (
            ui / "routes" / "builder" / "utils" / "validation" / "rules" / "validateMinimumWorkflow.ts",
            [
                ("or AAP Job)", f"or {short} Job)"),
            ],
        ),
        (
            ui / "routes" / "builder" / "components" / "AAPCredentialStatus.tsx",
            [
                # Note: intentionally preserves compatibleTypeNames={['Ansible Automation Platform']}
                # which filters backend DB credential_types.name.
                ("AAP credential not configured", f"{short} credential not configured"),
            ],
        ),
        (
            ui / "routes" / "builder" / "components" / "AAPIntegrationSelector.tsx",
            [
                (
                    'placeholder="Select an Ansible Automation Platform integration"',
                    f'placeholder="Select an {name} integration"',
                ),
                ("No AAP integrations configured", f"No {short} integrations configured"),
                ('integrationLabel="an AAP integration"', f'integrationLabel="an {short} integration"'),
            ],
        ),
        (
            ui / "routes" / "builder" / "registry" / "steps" / "registerAAPStep.ts",
            [
                ("label: 'AAP Execution',", f"label: '{short} Execution',"),
                (
                    "description: 'Execute Ansible Automation Platform jobs and workflows',",
                    f"description: 'Execute {name} jobs and workflows',",
                ),
                (
                    "keywords: ['ansible', 'aap', 'workflow', 'playbook', 'job', 'template'],",
                    f"keywords: ['{short_lower}', 'automation', 'ansible', 'aap', 'workflow', 'playbook', 'job', 'template'],",
                ),
                ("selectionTitle: 'Select an AAP execution step',", f"selectionTitle: 'Select an {short} execution step',"),
                ("label: 'Launch AAP job template',", f"label: 'Launch {short} job template',"),
                ("formTitle: 'Configure AAP Job Template',", f"formTitle: 'Configure {short} Job Template',"),
                ("label: 'Launch AAP workflow template',", f"label: 'Launch {short} workflow template',"),
                ("formTitle: 'Configure AAP Workflow Template',", f"formTitle: 'Configure {short} Workflow Template',"),
                ("label: 'AAP Job Template',", f"label: '{short} Job Template',"),
                ("label: 'AAP Workflow Template',", f"label: '{short} Workflow Template',"),
                ("'Invalid AAP execution type'", f"'Invalid {short} execution type'"),
                ("'Failed to add AAP step'", f"'Failed to add {short} step'"),
            ],
        ),
        (
            ui / "routes" / "builder" / "step-forms" / "AAPResourcePickers.tsx",
            [
                ('hint="AAP organization to browse resources from"', f'hint="{short} organization to browse resources from"'),
                ('hint="AAP job template to launch"', f'hint="{short} job template to launch"'),
                ("View job template in AAP", f"View job template in {short}"),
            ],
        ),
        (
            ui / "routes" / "builder" / "step-forms" / "AAPWorkflowTemplateResourcePickers.tsx",
            [
                ('hint="AAP organization to browse resources from"', f'hint="{short} organization to browse resources from"'),
                ('hint="AAP workflow template to launch"', f'hint="{short} workflow template to launch"'),
                ("View workflow template in AAP", f"View workflow template in {short}"),
            ],
        ),
        (
            ui / "routes" / "builder" / "step-forms" / "shared" / "AAPErrorAlert.tsx",
            [
                ('title="Failed to load AAP resources"', f'title="Failed to load {short} resources"'),
            ],
        ),
        (
            ui / "routes" / "builder" / "step-forms" / "shared" / "stepFieldHelpText.ts",
            [
                ("external systems like Ansible Automation Platform or", f"external systems like {name} or"),
                ("Select the Ansible Automation Platform organization", f"Select the {name} organization"),
                ("Select the AAP job template to launch", f"Select the {short} job template to launch"),
                ("filter job runs in AAP.", f"filter job runs in {short}."),
                ("determine which AAP execution nodes", f"determine which {short} execution nodes"),
                ("Select the AAP workflow template to launch", f"Select the {short} workflow template to launch"),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "IdentityProvidersPageToolbar.tsx",
            [
                ("Add Ansible Automation Platform", f"Add {name}"),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "IdentityProvidersTab.tsx",
            [
                ("Add Ansible Automation Platform", f"Add {name}"),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "identity-providers" / "AAPSetupModal.tsx",
            [
                (
                    "Authenticate with a pre-generated token from Ansible Automation Platform",
                    f"Authenticate with a pre-generated token from {name}",
                ),
                (
                    "Authenticate with a local Ansible Automation Platform admin username and password",
                    f"Authenticate with a local {name} admin username and password",
                ),
                (
                    "title: 'Ansible Automation Platform identity provider created'",
                    f"title: '{name} identity provider created'",
                ),
                (
                    "title: 'Failed to add Ansible Automation Platform'",
                    f"title: 'Failed to add {name}'",
                ),
                (
                    'title="Add Ansible Automation Platform as a provider"',
                    f'title="Add {name} as a provider"',
                ),
                (
                    'label="Ansible Automation Platform URL"',
                    f'label="{name} URL"',
                ),
                (
                    'placeholder="https://aap.example.com"',
                    f'placeholder="https://{short_lower}.example.com"',
                ),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "identity-providers" / "IdentityProviderDetail.tsx",
            [
                ('label="AAP role mapping"', f'label="{short} role mapping"'),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "identity-providers" / "IdentityProviderFormFields.tsx",
            [
                ('label="Map AAP system roles to groups"', f'label="Map {short} system roles to groups"'),
                ('hint="Map AAP system roles ', f'hint="Map {short} system roles '),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "identity-providers" / "aapSetupSchema.ts",
            [
                ("'Ansible Automation Platform URL is required'", f"'{name} URL is required'"),
            ],
        ),
        (
            ui / "routes" / "access-management" / "authentication" / "identity-providers" / "idpTypePresets.ts",
            [
                ("label: 'Ansible Automation Platform',", f"label: '{name}',"),
            ],
        ),
        (
            contracts / "node-output-schemas.ts",
            [
                ("description: 'Ansible Automation Platform job ID'", f"description: '{name} job ID'"),
                ("description: 'URL to view job in Ansible Automation Platform UI'", f"description: 'URL to view job in {name} UI'"),
                ("description: 'Ansible Automation Platform workflow job ID'", f"description: '{name} workflow job ID'"),
                (
                    "description: 'URL to view workflow job in Ansible Automation Platform UI'",
                    f"description: 'URL to view workflow job in {name} UI'",
                ),
            ],
        ),
    ]

    total_replacements = 0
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

    print(
        f"Debranded AP icon + ProviderIcon + {len(edits)} files "
        f"({total_replacements} replacements) -> name={name!r}, short={short!r}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
