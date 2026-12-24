# auto-pr commits the whole index after staging one manifest. Reject any
# pre-staged files and any tracked edits outside the manifest tree first.
git diff --cached --quiet --
if ($LASTEXITCODE -ne 0) { throw 'Excavator requires an empty Git index before staging updates.' }
$outside = git diff --name-only -- . ':(exclude,glob)bucket/**/*.json'
if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect Excavator changes.' }
if ($outside) { throw "Unexpected changes outside bucket manifests: $($outside -join ', ')" }
