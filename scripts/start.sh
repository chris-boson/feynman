#!/bin/bash
set -e -o pipefail

#--------------------------------------------------------------------------------------------------
# Regenerate spec-kit scaffold (templates, scripts, commands)
#--------------------------------------------------------------------------------------------------
if command -v specify &> /dev/null; then
    specify init . --ai claude --here --force || true
    # Restore constitution — specify init overwrites it with a blank template
    git checkout HEAD -- .specify/memory/constitution.md 2>/dev/null || true
fi
