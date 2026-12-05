$ErrorActionPreference = 'Stop'

Write-Host 'FixMate release checks'

flutter analyze
flutter test
npm test
npm audit --omit=dev

Write-Host 'Automated release checks passed.'
