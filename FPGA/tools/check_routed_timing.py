"""Fail-closed Vivado 2025.2 routed setup/hold/pulse-width/bus-skew gate.
CDC, I/O timing coverage and methodology still require owner review.
"""
from decimal import Decimal
from pathlib import Path
import argparse
import hashlib
import json
import re
def number(token):
    if not re.fullmatch(r"[+-]?\d+(?:\.\d+)?", token):
        raise ValueError("Missing/non-numeric timing metric: " + token)
    value = Decimal(token)
    if not value.is_finite():
        raise ValueError("Nonfinite timing metric")
    return value

def timing_summary(text):
    marker = "| Design Timing Summary"
    if text.count(marker) != 1:
        raise ValueError("Exactly one design timing summary is required")
    section = text.split(marker, 1)[1].split("| Clock Summary", 1)[0]
    rows = [line.split() for line in section.splitlines() if re.match(r"^\s+[+-]?\d", line)]
    if len(rows) != 1 or len(rows[0]) != 12:
        raise ValueError("Exactly one 12-column numerical design summary row is required")
    values = [number(token) for token in rows[0]]
    output = {}
    for offset, key in ((0, "setup"), (4, "hold"), (8, "pulse_width")):
        worst, total_negative, failures, endpoints = values[offset:offset+4]
        if failures != int(failures) or endpoints != int(endpoints) or failures < 0 or endpoints <= 0 or failures > endpoints:
            raise ValueError("Missing/invalid endpoint coverage for " + key)
        passed = not worst.is_signed() and total_negative == 0 and failures == 0
        output[key] = {"worst_slack_ns": str(worst), "total_negative_slack_ns": str(total_negative),
                       "failing_endpoints": int(failures), "total_endpoints": int(endpoints), "pass": passed}
    return output

def bus_skew(text):
    start = re.search(r"(?m)^1\. Bus Skew Report Summary\r?\n-+\r?\n", text)
    stop = re.search(r"(?m)^2\. Bus Skew Report Per Constraint\r?\n-+\r?\n", text)
    if not start or not stop or stop.start() <= start.end():
        raise ValueError("Complete bus-skew summary and constraint-detail sections required")
    summary = text[start.end():stop.start()]
    detail = text[stop.end():]
    beginnings = list(re.finditer(r"(?m)^(\d+)\s+(\d+)\s+", summary))
    if not beginnings:
        raise ValueError("No constrained bus-skew records")
    ids = [int(match[1]) for match in beginnings]
    detail_ids = [int(value) for value in re.findall(r"(?m)^Id:\s*(\d+)\s*$", detail)]
    if ids != list(range(1, len(ids)+1)) or detail_ids != ids:
        raise ValueError("Incomplete/duplicate bus-skew constraints")
    constraints = []
    for i, start_row in enumerate(beginnings):
        end = beginnings[i+1].start() if i+1 < len(beginnings) else len(summary)
        block = summary[start_row.start():end]
        numeric = re.findall(r"(?m)^\s+(?:Slow|Fast)\s+([+-]?\d+(?:\.\d+)?)\s+([+-]?\d+(?:\.\d+)?)\s+([+-]?\d+(?:\.\d+)?)\s*$", block)
        if len(numeric) != 1:
            raise ValueError("Exactly one requirement/actual/slack row per bus constraint is required")
        requirement, actual, slack = map(number, numeric[0])
        if requirement <= 0 or actual < 0:
            raise ValueError("Invalid bus-skew requirement/actual")
        constraints.append({"id": ids[i], "requirement_ns": str(requirement), "actual_ns": str(actual), "slack_ns": str(slack), "pass": not slack.is_signed()})
    details = re.split(r"(?m)^Id:\s*\d+\s*$", detail)[1:]
    for block, row in zip(details, constraints):
        slack_lines = re.findall(r"(?m)^Slack \((MET|VIOLATED)\)\s*:\s*([+-]?\d+(?:\.\d+)?)ns", block)
        if not slack_lines:
            raise ValueError("No numerical bus-skew paths for constraint " + str(row["id"]))
        if any(label == "VIOLATED" or number(value).is_signed() for label, value in slack_lines):
            row["pass"] = False
    return {"constraints": constraints, "pass": all(row["pass"] for row in constraints),
            "worst_slack_ns": str(min(number(row["slack_ns"]) for row in constraints))}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--route', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    result = {'status': 'ROUTED_REPORT_GATE_REJECTED', 'hardware_operations': False,
              'scope': 'Numerical timing only; CDC/coverage/methodology review remains required'}
    try:
        reports = {}
        for name in ('timing_summary.rpt', 'bus_skew.rpt'):
            data = (args.route / name).read_bytes()
            text = data.decode('utf-8-sig')
            for pattern in (r'\| Tool Version\s*:\s*Vivado v\.2025\.2\b',
                            r'\| Design\s*:\s*waveform_generator_top\s*$',
                            r'\| Design State\s*:\s*Routed\s*$'):
                if not re.search(pattern, text, re.M):
                    raise ValueError('Unexpected report identity: '+name)
            reports[name] = text
            result.setdefault('report_sha256', {})[name] = hashlib.sha256(data).hexdigest()
        result['timing'] = timing_summary(reports['timing_summary.rpt'])
        result['bus_skew'] = bus_skew(reports['bus_skew.rpt'])
        passed = all(row['pass'] for row in result['timing'].values()) and result['bus_skew']['pass']
        result['status'] = 'ROUTED_NUMERICAL_TIMING_PASS_REVIEW_PENDING' if passed else 'ROUTED_TIMING_FAIL'
    except (ValueError, OSError, UnicodeError) as error:
        result['error'] = str(error)
        passed = False
    args.output.write_text(json.dumps(result, indent=2)+'\n', encoding='utf-8')
    print(result['status'])
    return 0 if passed else 3

if __name__ == '__main__':
    raise SystemExit(main())