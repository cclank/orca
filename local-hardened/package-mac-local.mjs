import { spawnSync } from 'node:child_process'
import { mkdirSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { getLocalBuildIdentity } from '../config/scripts/desktop-distribution/macos/build-mac-local.mjs'

const root = resolve(import.meta.dirname, '..')
process.chdir(root)

const identity = getLocalBuildIdentity()
mkdirSync(join(root, 'dist'), { recursive: true })
writeFileSync(
  join(root, 'dist', 'local-build-identity.json'),
  `${JSON.stringify(identity, null, 2)}\n`
)

console.log(`[local-hardened] Packaging ${identity.version} (commit ${identity.commit})...`)

const pack = spawnSync(
  'pnpm',
  [
    'exec',
    'electron-builder',
    '--config',
    'config/electron-builder.config.cjs',
    '--mac',
    '--arm64',
    '--dir',
    '--publish',
    'never'
  ],
  {
    cwd: root,
    stdio: 'inherit',
    env: {
      ...process.env,
      ORCA_BACKGROUND_LAUNCH: '1',
      ORCA_BUILD_COMMIT: identity.commit,
      ORCA_LOCAL_BUILD_VERSION: identity.version,
      ORCA_COMPUTER_MACOS_SIGN_IDENTITY: '-',
      CSC_IDENTITY_AUTO_DISCOVERY: 'false'
    }
  }
)
if (pack.error) throw pack.error
if (pack.status !== 0) process.exit(pack.status ?? 1)

for (const args of [
  ['--force', '--deep', '--sign', '-', 'dist/mac-arm64/Orca.app'],
  ['--verify', '--deep', '--strict', 'dist/mac-arm64/Orca.app']
]) {
  const signing = spawnSync('codesign', args, { cwd: root, stdio: 'inherit' })
  if (signing.error) throw signing.error
  if (signing.status !== 0) process.exit(signing.status ?? 1)
}

const telemetryVerify = spawnSync(
  'node',
  ['config/scripts/desktop-build/telemetry-contracts/verify-telemetry-constants.mjs', 'dist/mac-arm64'],
  { cwd: root, stdio: 'inherit' }
)
if (telemetryVerify.error) throw telemetryVerify.error
if (telemetryVerify.status !== 0) process.exit(telemetryVerify.status ?? 1)
