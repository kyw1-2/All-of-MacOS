#!/usr/bin/env bash
# Shared Ubuntu preflight: publication depends on this exact gate as well as XCTest.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -B scripts/test_aom_build_cache.py
for check in test_ci_change_kind test_tool_headers test_text_ink test_preview_guards test_app_activation test_quiet_native test_view_opacity test_ui_snapshot_plan test_ci_release_paths test_ci_suite_report test_clipboard_key_docs test_core_framework_boundary test_ci_swift_warnings test_ci_signature_policy test_ci_changed_coverage; do
  python3 -I -B "scripts/$check.py"
done
