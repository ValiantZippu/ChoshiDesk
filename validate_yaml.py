#!/usr/bin/env python3
import yaml
import sys

try:
    with open(r'G:\Bunker\Admin\Kawaru\Development\ChoshiDesk Project\ChoshiDesk\ChoshiDesk\.github\workflows\build-choshi.yml', 'r') as f:
        data = yaml.safe_load(f)
    print("YAML is valid")
    print("Jobs:", list(data.get("jobs", {}).keys()))
    
    # Check for continue-on-error
    for job_name, job_data in data.get("jobs", {}).items():
        if isinstance(job_data, dict):
            steps = job_data.get("steps", [])
            for i, step in enumerate(steps):
                if isinstance(step, dict) and step.get("continue-on-error") == True:
                    print(f"WARNING: Job '{job_name}' step {i} has continue-on-error: true")
    
    print("\nAll jobs checked for continue-on-error")
    
except Exception as e:
    print(f"YAML error: {e}")
    sys.exit(1)