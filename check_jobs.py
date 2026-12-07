#!/usr/bin/env python3
import yaml
import sys

try:
    with open(r'G:\Bunker\Admin\Kawaru\Development\ChoshiDesk Project\ChoshiDesk\ChoshiDesk\.github\workflows\build-choshi.yml', 'r') as f:
        data = yaml.safe_load(f)
    for job_name, job_data in data.get("jobs", {}).items():
        if isinstance(job_data, dict):
            steps = job_data.get("steps", [])
            print(f"Job: {job_name}, Steps: {len(steps)}")
            for i, step in enumerate(steps):
                if isinstance(step, dict):
                    step_name = step.get("name", "unnamed")
                    run = step.get("run", "")
                    if run:
                        print(f"  Step {i}: {step_name} - {run[:80] if len(run) > 80 else run}...")
                    else:
                        print(f"  Step {i}: {step_name} - (no run)")
except Exception as e:
    print(f"Error: {e}")
    sys.exit(1)