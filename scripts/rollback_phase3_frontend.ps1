# =============================================================================
# Script: scripts/rollback_phase3_frontend.ps1
# Description:
#   Rollback script for Phase 3 (Frontend changes).
#   Reverts modified frontend source code to clean git state and verifies build.
# =============================================================================

Write-Host "=== MK MONGUNO LAB: FRONTEND ROLLBACK SCRIPT ===" -ForegroundColor Yellow

# Step 1: Discard local modifications in src/
Write-Host "1. Discarding modifications in src/..." -ForegroundColor Cyan
git checkout HEAD -- src/

# Step 2: Verify git status
Write-Host "2. Verifying git status for src/..." -ForegroundColor Cyan
git status --short src/

# Step 3: Run TypeScript build check
Write-Host "3. Verifying build compiles cleanly..." -ForegroundColor Cyan
npm.cmd run build

if ($LASTEXITCODE -eq 0) {
    Write-Host "FRONTEND ROLLBACK COMPLETE: Application compiles cleanly." -ForegroundColor Green
} else {
    Write-Host "ERROR: Build failed after git restore. Inspect errors above." -ForegroundColor Red
}

