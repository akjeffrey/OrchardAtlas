# Installing with Samsung Auto Blocker enabled

Current GitHub downloads are signed debug APKs built by `.github/workflows/phone-trial.yml`. The workflow restores a permanent signing identity so successive APKs update the same app. Signing does not make a browser/file download an approved-store installation, and switching to release signing alone will not override Samsung Auto Blocker.

Samsung documents that Auto Blocker permits approved stores such as Google Play and Galaxy Store and blocks other sources. Google Play Protect is a separate check: a specific harmful-app warning needs its own investigation. Do not disable protection as the app's normal distribution flow.

## Recommended next distribution step: Google Play internal testing

1. Create and verify a Google Play Console developer account. Google's current stated registration fee is US$25 once. A Play testing track can distribute to invited testers without launching a public production release; follow the account/track requirements shown in Console.
2. Prepare a non-debuggable release Android App Bundle (AAB), using properly managed upload signing and Play App Signing. The current debug APK is not the release bundle. Keep signing material outside Git, in local secure storage or GitHub Actions secrets, and restrict build access. Keep the offline/local-data build configuration unless a connected backend is explicitly intended.
3. Decide the existing-install signing migration before publishing. Preserve the installed package/certificate when feasible and accepted by Play; do not silently change either. The current debug signing certificate may not be suitable for store use. If a different app-signing certificate/package is required, export a verified Drive backup first and plan a one-time new install/restore. An incompatible certificate cannot update the existing installation in place.
4. Register the actual Play app-signing certificate fingerprint for the Google Maps Android key restrictions (and Firebase/OAuth integrations if used). Check permissions, privacy/disclosures, app identity and required Console declarations for the chosen track.
5. Upload the release AAB to Internal testing, add the tester Google accounts and share the opt-in link. Testers install/update through Google Play rather than a GitHub ZIP/APK. Check maps, backup restoration and update compatibility before wider distribution.

This task documents the path; it does not change the package/signing identity, purchase a developer account, publish a Play release or configure new credentials. Those require a separate distribution setup.

Official references, checked 2026-11-29:

- [Samsung Auto Blocker](https://docs.samsungknox.com/admin/fundamentals/whitepaper/samsung-knox-mobile-security/system-security/samsung-auto-blocker/)
- [Create a Play Console account and registration fee](https://support.google.com/googleplay/android-developer/answer/6112435?hl=en)
- [Set up internal testing](https://support.google.com/googleplay/android-developer/answer/9845334?hl=en)
- [Play App Signing and existing signing identities](https://support.google.com/googleplay/android-developer/answer/9842756?hl=en)
