# CampusConnect deployment

Deploy Laravel and MySQL as two services in the same Railway project. Host the compiled Flutter Web client on Vercel and attach the signed Android APK to a GitHub Release.

## 1. Prepare the GitHub source

1. Open the intended Git checkout and review the deployment files. Ensure GitHub contains the Laravel and Flutter source and all three lockfiles (`composer.lock`, `package-lock.json`, `campusconnect_mobile/pubspec.lock`). Review `git status --short` and `git ls-files` for previously tracked credentials, signing files, and generated files. Ignore rules only affect untracked files.
2. Confirm the release branch and push it only after approval. Connecting a branch with auto-deploy enabled lets Railway deploy subsequent pushes.
3. Laravel 11's published security support ended on March 12, 2026. Keep the requested Laravel 11 baseline for validating this deployment configuration. Run `composer audit --locked --no-dev` as a release check. The December 15, 2026 audit found 62 advisories affecting 10 locked packages, including findings whose fixed Laravel versions are outside 11.x. Resolve the advisories and the framework support gap before a public production launch. [Laravel support policy](https://laravel.com/docs/11.x/releases#support-policy)

## 2. Set up Railway

1. Create a project and add a MySQL database service named `MySQL`. Check that its persistent volume is attached and keep database traffic on the project's private network.
2. Add a service from the approved GitHub repository and branch. Use the following service settings. Stage the variables and settings before the first successful deploy.

| Setting | Value |
| --- | --- |
| Source | Approved GitHub repository and release branch |
| Root directory | Repository root (`/`, or leave blank) |
| Builder | Dockerfile. Railway discovers the root `Dockerfile`. |
| Dockerfile path | `Dockerfile` relative to the service root |
| Custom build command | Blank |
| Pre-deploy command | `php artisan migrate --force` |
| Start command | `/usr/local/bin/start-web` |
| Healthcheck path | `/api/v1/health` |
| Healthcheck timeout | `120` seconds |
| Public networking | Generate an HTTPS domain for the Laravel service. Use Railway's detected port and leave the service `PORT` variable unset. |
| Initial replicas | 1 |

For a legacy service that supports Config as Code, the config file path is `/railway.toml`. Railway documents legacy Config as Code support through December 31, 2026. Enter the table values in the dashboard for new services and verify the effective settings in deployment details. The image also includes the same default start command. [Dockerfile builds](https://docs.railway.com/builds/dockerfiles) · [Railway Config as Code](https://docs.railway.com/config-as-code/reference)

3. Set the following variables on the **Laravel** service. Replace the example HTTPS hosts and generated key. Keep the MySQL references as written when the database service is named `MySQL`. Use the actual service name in those references if it differs. [Railway MySQL variables](https://docs.railway.com/databases/mysql)

```dotenv
APP_NAME=CampusConnect
APP_ENV=production
APP_DEBUG=false
APP_KEY=base64:<generated-key>
APP_URL=https://campusconnect-api.example.com
ASSET_URL=https://campusconnect-api.example.com
LOG_CHANNEL=stderr
LOG_LEVEL=info
DB_CONNECTION=mysql
DB_HOST=${{MySQL.MYSQLHOST}}
DB_PORT=${{MySQL.MYSQLPORT}}
DB_DATABASE=${{MySQL.MYSQLDATABASE}}
DB_USERNAME=${{MySQL.MYSQLUSER}}
DB_PASSWORD=${{MySQL.MYSQLPASSWORD}}
SESSION_DRIVER=database
SESSION_SECURE_COOKIE=true
CACHE_STORE=database
QUEUE_CONNECTION=sync
CORS_ALLOWED_ORIGINS=https://campusconnect-web.example.com
```

Generate the key once with `php artisan key:generate --show` from an installed Laravel checkout. Paste the output directly into Railway's secret variable field and keep it across deployments. Leave `DB_URL` unset when using the individual MySQL references. Use Vercel's stable production origin for `CORS_ALLOWED_ORIGINS`, including scheme and without a trailing slash or path. Separate multiple approved origins with commas. Save any origin update and redeploy Laravel before testing sign-in. Bearer tokens travel in `Authorization`, with CORS credential mode disabled. Sanctum SPA cookies and `SANCTUM_STATEFUL_DOMAINS` are unnecessary for this client.

### Allow Flutter Web running on localhost to call Railway

On the **Laravel API service** in Railway, set these values for the current Flutter Web development session.

```dotenv
APP_ENV=production
CORS_ALLOWED_ORIGINS=http://localhost:63770
```

The origin must match the browser address exactly, including the port and scheme. Use the Flutter Web origin without a trailing slash or path. To keep that port across runs, start Flutter with `flutter run -d chrome --web-port=63770 --dart-define=BASE_URL=https://campusconnect-production-1308f3c0.up.railway.app/api/v1`. When Vercel is available, add its exact HTTPS origin to the comma-separated list. Keep the localhost entry only while developers need it. Native Flutter clients send bearer tokens without relying on browser CORS.

Apply the Railway variable changes and redeploy the approved revision. The Docker build and startup script leave Laravel configuration uncached. If a custom deployment caches configuration, clear the existing cache with `php artisan config:clear` in the running container using the current service variables. If caching is enabled in that workflow, rebuild it with `php artisan config:cache` after the variables are available. For local `.env` edits, run `php artisan config:clear` if configuration was previously cached. [Laravel configuration caching](https://laravel.com/docs/11.x/configuration#configuration-caching)

Run the preflight against the active Railway deployment after applying the change.

```powershell
curl.exe -i -X OPTIONS "https://campusconnect-production-1308f3c0.up.railway.app/api/v1/auth/register" -H "Origin: http://localhost:63770" -H "Access-Control-Request-Method: POST" -H "Access-Control-Request-Headers: content-type,authorization"
```

Expect HTTP 204 with `Access-Control-Allow-Origin: http://localhost:63770`, `POST` in `Access-Control-Allow-Methods`, and both requested headers in `Access-Control-Allow-Headers`. A 204 without the matching allow-origin header still fails in Chrome.

### Deploy the approved revision

The Docker build runs Composer with production dependencies and checks platform requirements, then builds Vite assets with `npm ci --include=dev` and `npm run build`. Apache serves `public/` on `0.0.0.0:$PORT` and passes the Authorization header to PHP. Railway terminates TLS at its public edge. Apache uses the forwarded scheme to keep generated API links on HTTPS. [Railway edge request headers](https://docs.railway.com/networking/public-networking/specs-and-limits) Runtime directories under `storage/` and `bootstrap/cache/` are writable by Apache's worker user. The application uses MySQL for sessions and cache and sends logs to stderr.

## 3. Database migrations and smoke tests

Railway executes `php artisan migrate --force` in a separate pre-deploy container on the private network. It applies pending migrations and stops the deployment if the command fails. Use a verified backup for an existing production database, serialize deployments that include schema changes, and keep migrations compatible with the revision still serving traffic during rollout. MySQL DDL may leave a partially applied change on failure. Check the schema and migration history before retrying. [Railway pre-deploy commands](https://docs.railway.com/deployments/pre-deploy-command)

For an existing installation, import the intended data and matching migration history through an authorized MySQL restore before the first application rollout. A fresh deployment starts with empty application tables. Create normal users via registration and provision required staff roles through an authorized operator. Keep demo seed data out of production. Review whether public registration and student-record write access for all authenticated users match the intended production access policy before importing real student records.

From the deployed backend container, `php artisan migrate:status` checks the migration history. If a manual migration is necessary, run `php artisan migrate --force` from a Railway shell with private network access after checking deployment and database state.

```bash
docker build -t campusconnect-api .
curl -fsS https://campusconnect-api.example.com/api/v1/health
curl -i https://campusconnect-api.example.com/api/v1/auth/me
curl -i -X OPTIONS https://campusconnect-api.example.com/api/v1/auth/me \
  -H "Origin: https://campusconnect-web.example.com" \
  -H "Access-Control-Request-Method: GET" \
  -H "Access-Control-Request-Headers: authorization,content-type"
```

Expect HTTP 200 from health, HTTP 401 from the unauthenticated profile request, and a successful preflight that echoes the approved origin and allows Authorization. Repeat the preflight with an unrelated origin and confirm it receives no `Access-Control-Allow-Origin` header. The health endpoint checks HTTP and Laravel boot. Confirm the database-backed path separately by signing in with a dedicated account, opening a protected screen, and testing logout.

## 4. Deploy Flutter Web to Vercel

The production frontend is https://campusconnect-web-khaki.vercel.app. Flutter uses the Railway API at `https://campusconnect-production-1308f3c0.up.railway.app/api/v1`. The script builds locally, creates a static Vercel Build Output API directory from `build/web/`, and uploads that output. Keep the Vercel framework preset Other and the install and build overrides empty. [Vercel prebuilt deployments](https://vercel.com/docs/cli/deploy)

Run from `campusconnect_mobile/` in PowerShell. The lockfile requires Flutter 3.41 or newer with Dart 3.11 or newer. This deployment used Flutter 3.41.9.

```powershell
# One-time setup on an unlinked machine.
npm.cmd install -g vercel
vercel.cmd whoami
# If whoami reports that you are signed out, run vercel.cmd login.
vercel.cmd link --project campusconnect-web

# Build and publish a production update.
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File ./scripts/deploy-vercel.ps1
```

Use `-BuildOnly` to check and stage the frontend locally. Use `-UseExistingBuild` after a successful manual production build to verify and publish the existing output. The script checks the compiled API URL before staging. Flutter Web keeps its hash URL strategy, such as `/#/login`. Vercel also serves the entry point for extensionless paths and returns 404 for missing static assets. Entry points and the main JavaScript bundle are revalidated on each visit.

Set the following value on the Railway Laravel service, preserving any other approved origins already configured.

```dotenv
CORS_ALLOWED_ORIGINS=http://localhost:63770,https://campusconnect-web-khaki.vercel.app
```

After applying the Railway change, repeat the preflight check with the Vercel origin. Test browser refresh, navigation, and authenticated API requests with an approved test account. Sign-in issues a new token and revokes prior tokens for that account.

## 5. Build and publish an Android APK

Install the Android SDK, its build tools, and the JDK required by Flutter and the Android Gradle plugin. Check the toolchain with `flutter doctor -v`. Use the same signing key and application ID for subsequent updates. The application ID currently uses `com.example.campusconnect_mobile`.

1. Generate a distribution key once. This command prompts for passwords. Keep the keystore and passwords in secure storage.

   ```powershell
   keytool -genkeypair -v -keystore "$env:USERPROFILE/campusconnect-release.jks" -storetype JKS -alias campusconnect -keyalg RSA -keysize 2048 -validity 10000
   ```

2. Create `campusconnect_mobile/android/key.properties` locally using the following fields. Forward slashes work for Windows paths. Supply the actual path and passwords locally.

   ```properties
   storeFile=C:/path/to/campusconnect-release.jks
   storePassword=<keystore-password>
   keyAlias=campusconnect
   keyPassword=<key-password>
   ```

3. From `campusconnect_mobile`, build the APK. Use a higher build number for subsequent releases.

   ```powershell
   flutter pub get
   flutter build apk --release --dart-define=BASE_URL=https://campusconnect-api.example.com/api/v1
   ```

4. Verify `build/app/outputs/flutter-apk/app-release.apk` with `apksigner verify --print-certs` and compare its signer fingerprint with the distribution key. Local builds without `key.properties` use the debug key. Install the release APK on a test device and verify sign-in against Railway.
5. After approval, create a GitHub Release from a tag on the approved revision and attach `app-release.apk`. [Flutter Android release signing](https://docs.flutter.dev/deployment/android)

## Local development

Keep the existing Laragon `.env` and database. Flutter continues to default to `http://10.0.2.2:8000/api/v1` on the Android emulator and `http://127.0.0.1:8000/api/v1` on desktop and web. With Laravel's `APP_ENV=local`, browser requests from localhost and 127.0.0.1 are allowed on arbitrary development ports. Use `CORS_ALLOWED_ORIGINS` to add any custom Laragon or LAN origin. Use a separate MySQL schema for `php artisan test` and migrate it first.
