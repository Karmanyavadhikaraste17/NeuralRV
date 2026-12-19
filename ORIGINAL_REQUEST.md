# Original User Request

## Initial Request — 2026-09-23T10:17:13Z

# Teamwork Project Prompt — Draft

> Status: Launched
> Goal: Craft prompt → get user approval → delegate to teamwork_preview
> Requested team: Use a very large team of agents.

Use a very large team of agents. Clean, optimize, and thoroughly document the entire `riscv_soc` codebase (Verilog and C files). Create two sets of documentation using Git branches: a professional English version pushed to GitHub on `main`, and a highly detailed 'Desi Hinglish' version on a `local-study` branch with block-by-block explanations so the user can easily understand the architecture. Remove obsolete files by safely archiving them.

Working directory: `c:\recent project\recent project\Pipeline\riscv_soc`
Integrity mode: development

## Requirements

### R1. Codebase Cleanup & Archiving
Identify all obsolete, redundant, or unused Verilog and C files (e.g., old Phase 1/2 files) and move them into an `archive/` folder. The active project root and `src`/`rtl` directories should only contain the clean, active pipeline architecture.

### R2. Professional GitHub Version (`main` branch)
Optimize the active code and add clean, professional English comments. Commit these changes to the `main` branch and push the polished project to the user's connected GitHub repository.

### R3. Local Educational Version (`local-study` branch)
Create and checkout a new Git branch named `local-study`. On this branch, deeply annotate the Verilog and C files with "Desi Hinglish" comments. The comments must break down every major block, function, and interface, explaining exactly what it does, why it exists, and how it connects to the broader NeuralRV architecture.

## Acceptance Criteria

### Cleanup Verification
- [ ] An `archive/` directory exists and contains the identified obsolete files.
- [ ] The active files in the project can be syntactically verified (e.g., passing a basic syntax check or building the software payload without errors).

### Git & Professional Version Verification
- [ ] `git branch` confirms the existence of both `main` and `local-study` branches.
- [ ] `git log origin/main..main` (or similar) shows the professional version was successfully pushed to the remote repository.

### Hinglish Educational Verification
- [ ] An independent agent review confirms that the files on the `local-study` branch contain extensive block-by-block inline comments written specifically in "Desi Hinglish" (a mix of Hindi and English).
- [ ] The comments accurately map hardware/software components to their architectural purpose.
