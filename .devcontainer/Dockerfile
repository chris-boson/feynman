FROM mcr.microsoft.com/devcontainers/typescript-node:20

# Install Claude Code CLI
RUN curl -fsSL https://claude.ai/install.sh | bash

# Install uv (Python package manager)
ENV PATH="/root/.local/bin:$PATH"
RUN curl -LsSf https://astral.sh/uv/install.sh | sh

# Install specify-cli (spec-kit) — uses git credential from line 32
RUN uv tool install specify-cli --from "git+https://github.com/github/spec-kit.git"

# Add Claude Code to PATH for all users
ENV PATH="/home/node/.claude/local/bin:${PATH}"
