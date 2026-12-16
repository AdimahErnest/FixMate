# FixMate Deployment Runbook

## 1. Rotate and configure credentials

Revoke all credentials exposed in source history or earlier builds. Configure production-only secrets outside the repository:

- Supabase URL and publishable key for Flutter
- Supabase service-role key for the API only
- Fapshi live credentials and webhook secret
- Twilio Verify credentials for WhatsApp and SMS
- Supabase Auth email confirmation enabled with a working SMTP provider
- `CORS_ALLOWED_ORIGIN` set to the exact HTTPS web origin
- `VERIFICATION_RETENTION_JOB_TOKEN`
- `FIXMATE_ALERT_WEBHOOK_URL`

Never put the service-role, Fapshi, Twilio, or webhook secrets into Flutter or GitHub Actions repository variables.

## 2. Deploy Supabase

Apply every migration in filename order to staging, then production. Configure Auth email confirmation, recovery email templates, OTP length, a minimum password length of 6 with character-composition requirements disabled, Realtime notifications, Storage policies, and public product and profile image access. Verify profile images can be uploaded, displayed publicly, and removed.

## 3. Deploy the API

Build and run the container:

```sh
docker build -t fixmate-api .
docker run --rm -p 3000:3000 --env-file .env.production fixmate-api
```

Configure `NODE_ENV=production`, HTTPS termination, health probes on `/health/live` and `/health/ready`, and the retention webhook job. Do not expose port 3000 directly when a reverse proxy or managed platform is available.

## 4. Build Flutter web

```sh
flutter build web --release \
  --dart-define=FIXMATE_SUPABASE_URL=https://your-project.supabase.co \
  --dart-define=FIXMATE_SUPABASE_PUBLISHABLE_KEY=your-publishable-key \
  --dart-define=FIXMATE_API_URL=https://api.example.com
```

Deploy `build/web` behind HTTPS. Configure SPA fallback to `index.html`. Set Supabase Auth redirect URLs and CORS origins for the final web domain.

## 5. Android release

Create a private keystore outside Git:

```sh
keytool -genkeypair -v -keystore fixmate-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias fixmate
```

Copy `android/key.properties.example` to `android/key.properties` and replace every placeholder. The keystore and key properties must remain untracked.

```sh
flutter build appbundle --release \
  --dart-define=FIXMATE_SUPABASE_URL=https://your-project.supabase.co \
  --dart-define=FIXMATE_SUPABASE_PUBLISHABLE_KEY=your-publishable-key \
  --dart-define=FIXMATE_API_URL=https://api.example.com
```

Upload `build/app/outputs/bundle/release/app-release.aab` to Google Play Console. Preserve the upload keystore and API signing records through release tooling.

## 6. iOS release

On macOS, open `ios/Runner.xcworkspace`, register `com.fixmate.app` in Apple Developer, select a signing team, enable required capabilities, and archive in Xcode. Photo-library usage text is already declared in `Info.plist`.

## 7. Launch validation

- Run `flutter analyze` and `flutter test`.
- Run `npm test` and `npm audit --omit=dev`.
- Verify liveness/readiness endpoints.
- Complete a sandbox or staging subscription payment and product payment.
- Verify stock restoration for failed or expired product payments.
- Test suspended users, expired verification, and notification delivery.
- Test password recovery and all signup OTP methods: email, WhatsApp, and SMS.
- Verify retention cleanup in staging before enabling live schedules.
- Exercise web, Android, and iOS builds with production URLs.
