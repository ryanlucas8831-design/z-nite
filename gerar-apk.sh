#!/usr/bin/env bash
# Monta o Zenit para Android (Capacitor 8, Android 16 / API 36) e gera:
#   Zenit.apk  -> para instalar direto no celular
#   Zenit.aab  -> para enviar à Play Store
# Os dois saem assinados com a chave guardada nos Secrets do GitHub
# (ZENIT_KEYSTORE_B64 e ZENIT_KEY_PASSWORD). A chave nunca fica no repositório.
# Desde a 5.1 o app inteiro vai dentro do APK (não carrega mais do site).
# O endereço interno do app continua sendo o do site, para o celular manter os
# dados, a conta e o login que já estavam salvos.
set -euo pipefail
if [ -z "${ZENIT_KEYSTORE_B64:-}" ] || [ -z "${ZENIT_KEY_PASSWORD:-}" ]; then
  echo "::error::Faltam os Secrets ZENIT_KEYSTORE_B64 e ZENIT_KEY_PASSWORD (Settings > Secrets and variables > Actions)."; exit 1
fi
OWNER="${GITHUB_REPOSITORY_OWNER,,}"
NAME="${GITHUB_REPOSITORY#*/}"
HOST="${OWNER}.github.io"
if [ "${NAME,,}" = "${HOST}" ]; then SUB=""; else SUB="${NAME}"; fi
URL="https://${HOST}/${SUB:+$SUB/}"
VER=$(grep -oE "const ZV ?= ?['\"][0-9.]+" index.html | head -1 | grep -oE "[0-9.]+$" || echo "1.0")
CODE=$(( ${GITHUB_RUN_NUMBER:-1} + 100 ))
echo "Endereço do Zenit: $URL · versão $VER ($CODE)"
rm -rf apk && mkdir -p "apk/www/${SUB}"
cp apk-package.json apk/package.json
cp apk-capacitor.json apk/capacitor.config.json
# O Capacitor junta o endereço e o caminho sem barra no meio, então o caminho começa com "/"
sed -i "s#__HOST__#${HOST}#; s#\"__PATH__/\"#\"/${SUB:+$SUB/}\"#" apk/capacitor.config.json
grep -q "\"appStartPath\": \"/" apk/capacitor.config.json || { echo "::error::O caminho do app ficou errado na configuração."; exit 1; }
# O app: index.html na raiz (o Capacitor abre ele em /${SUB}/) e o resto ao lado
WEB=(manifest.webmanifest icon-192.png icon-512.png icon-maskable-512.png apple-touch-icon.png favicon-32.png favicon-48.png badge-96.png privacidade.html privacy.html privacidad.html i18n-en.json i18n-es.json)
for f in "${WEB[@]}"; do cp "$f" "apk/www/${SUB}/$f"; done
cp index.html apk/www/index.html
# Desenhos dos mascotes das boas-vindas
cp -r mascotes "apk/www/${SUB}/mascotes"
# Marca a cópia do APK como "app inteiro no celular"
sed -i 's/const Z51_BUNDLED = false;/const Z51_BUNDLED = true;/' apk/www/index.html
grep -q 'const Z51_BUNDLED = true;' apk/www/index.html || { echo "::error::Não consegui marcar a versão do APK."; exit 1; }
grep -q "ZV=\"${VER}\"" apk/www/index.html || { echo "::error::A versão do index.html não bate ($VER)."; exit 1; }
cp icon-512.png apk/icon-512.png
cd apk
npm install --no-audit --no-fund
npx cap add android
# Tablet: deixa o app ampliar a tela (meta viewport com largura fixa). No celular nada muda.
MA=$(find android/app/src/main/java -name MainActivity.java | head -1)
[ -n "$MA" ] || { echo "::error::Não achei a MainActivity."; exit 1; }
PKG=$(grep -m1 '^package ' "$MA")
cat > "$MA" <<JAVA
$PKG

import android.os.Bundle;
import android.webkit.WebSettings;
import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
  @Override
  public void onCreate(Bundle savedInstanceState) {
    super.onCreate(savedInstanceState);
    try {
      WebSettings s = getBridge().getWebView().getSettings();
      s.setUseWideViewPort(true);
      s.setLoadWithOverviewMode(false);
    } catch (Exception e) { }
  }
}
JAVA
grep -q 'setUseWideViewPort(true)' "$MA" || { echo "::error::Não consegui ajustar a MainActivity."; exit 1; }
sudo apt-get install -y -qq imagemagick > /dev/null
RES=android/app/src/main/res
# Ícone do app: adaptável (Android 8+), com versão temática (Android 13+) e versões antigas
IC=../apk-icone
for f in fundo frente mono legado redondo marca; do [ -f "$IC/$f.png" ] || { echo "::error::Falta o arquivo apk-icone/$f.png."; exit 1; }; done
rm -rf "$RES/mipmap-anydpi-v26"; mkdir -p "$RES/mipmap-anydpi-v26"
for d in mdpi:48:108 hdpi:72:162 xhdpi:96:216 xxhdpi:144:324 xxxhdpi:192:432; do
  IFS=: read n s a <<< "$d"
  mkdir -p "$RES/mipmap-$n"
  convert "$IC/legado.png" -resize "${s}x${s}" "$RES/mipmap-$n/ic_launcher.png"
  convert "$IC/redondo.png" -resize "${s}x${s}" "$RES/mipmap-$n/ic_launcher_round.png"
  convert "$IC/fundo.png" -resize "${a}x${a}" "$RES/mipmap-$n/ic_launcher_background.png"
  convert "$IC/frente.png" -resize "${a}x${a}" "$RES/mipmap-$n/ic_launcher_foreground.png"
  convert "$IC/mono.png" -resize "${a}x${a}" "$RES/mipmap-$n/ic_launcher_monochrome.png"
done
for nm in ic_launcher ic_launcher_round; do
cat > "$RES/mipmap-anydpi-v26/$nm.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@mipmap/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>
</adaptive-icon>
XML
done
grep -q 'ic_launcher_background' "$RES/mipmap-anydpi-v26/ic_launcher.xml" || { echo "::error::Não consegui montar o ícone do app."; exit 1; }
# Tela de abertura: fundo escuro do Zenit com o ícone de cantos arredondados no meio
cp "$IC/marca.png" zenit-marca.png
for f in $(find "$RES" -name splash.png); do   # Android 11 ou mais antigo
  wh=$(identify -format "%w %h" "$f"); w=${wh% *}; h=${wh#* }; m=$(( (w<h?w:h) * 27 / 100 ))
  convert -size "${w}x${h}" xc:"#0B1030" \( zenit-marca.png -resize "${m}x${m}" \) -gravity center -composite -depth 8 -strip "$f"
done
mkdir -p "$RES/drawable-nodpi"   # Android 12 ou mais novo: abertura do próprio sistema
convert -size 960x960 xc:none \( zenit-marca.png -resize 440x440 \) -gravity center -composite -depth 8 -strip "$RES/drawable-nodpi/zenit_abertura.png"
STY="$RES/values/styles.xml"
grep -q 'windowSplashScreenBackground' "$STY" || sed -i 's#<item name="android:background">@drawable/splash</item>#<item name="android:background">@drawable/splash</item>\n        <item name="windowSplashScreenBackground">\#0B1030</item>\n        <item name="windowSplashScreenAnimatedIcon">@drawable/zenit_abertura</item>\n        <item name="postSplashScreenTheme">@style/AppTheme.NoActionBar</item>#' "$STY"
grep -q 'windowSplashScreenAnimatedIcon' "$STY" || { echo "::error::Não consegui ajustar a tela de abertura."; exit 1; }
# Ícone das notificações (estrela branca), lembretes e microfone (assistente por voz)
mkdir -p "$RES/drawable"
convert -size 96x96 xc:none -fill white -draw "polygon 48,6 59,36 92,37 66,57 75,89 48,70 21,89 30,57 4,37 37,36" "$RES/drawable/ic_stat_zenit.png"
MAN=android/app/src/main/AndroidManifest.xml
for perm in POST_NOTIFICATIONS SCHEDULE_EXACT_ALARM RECEIVE_BOOT_COMPLETED WAKE_LOCK RECORD_AUDIO MODIFY_AUDIO_SETTINGS VIBRATE; do
  grep -q "android.permission.$perm\"" "$MAN" || sed -i "s#<application#<uses-permission android:name=\"android.permission.$perm\" />\n    <application#" "$MAN"
done
# Versão e assinatura
GR=android/app/build.gradle
sed -i "s/versionCode 1$/versionCode ${CODE}/; s/versionName \"1.0\"/versionName \"${VER}\"/" "$GR"
# Limpa espaços e quebras de linha que vêm junto quando o Secret é colado do Windows
printf '%s' "$ZENIT_KEYSTORE_B64" | tr -d ' \r\n\t' | base64 -d > "$RUNNER_TEMP/zenit-upload.p12" || {
  echo "::error::O Secret ZENIT_KEYSTORE_B64 não é um texto válido. Cole de novo todo o conteúdo do arquivo zenit-b64.txt."; exit 1; }
ZK_PASS="$(printf '%s' "$ZENIT_KEY_PASSWORD" | tr -d '\r\n')"
ZK_PASS="${ZK_PASS#"${ZK_PASS%%[![:space:]]*}"}"; ZK_PASS="${ZK_PASS%"${ZK_PASS##*[![:space:]]}"}"
if ! keytool -list -storetype PKCS12 -keystore "$RUNNER_TEMP/zenit-upload.p12" -storepass "$ZK_PASS" -alias zenit > /dev/null 2>&1; then
  if keytool -list -storetype PKCS12 -keystore "$RUNNER_TEMP/zenit-upload.p12" -storepass "$ZK_PASS" > /dev/null 2>&1; then
    echo "::error::A senha está certa, mas a chave dentro do arquivo não se chama zenit. Crie a chave de novo com -alias zenit."
  else
    echo "::error::A senha do Secret ZENIT_KEY_PASSWORD não abre a chave (ou o arquivo zenit-b64.txt não é desta chave). Confira a senha ou crie a chave de novo."
  fi
  rm -f "$RUNNER_TEMP/zenit-upload.p12"; exit 1
fi
echo "Chave do APK conferida."
export ZK_FILE="$RUNNER_TEMP/zenit-upload.p12" ZK_PASS
cat >> "$GR" <<'GRADLE'

android {
    signingConfigs {
        zenit {
            storeFile file(System.getenv("ZK_FILE"))
            storePassword System.getenv("ZK_PASS")
            keyAlias "zenit"
            keyPassword System.getenv("ZK_PASS")
            storeType "pkcs12"
        }
    }
    buildTypes {
        release { signingConfig signingConfigs.zenit }
    }
}
GRADLE
npx cap sync android
cd android
chmod +x gradlew
./gradlew assembleRelease bundleRelease --no-daemon
cp app/build/outputs/apk/release/app-release.apk ../../Zenit.apk
cp app/build/outputs/bundle/release/app-release.aab ../../Zenit.aab
rm -f "$RUNNER_TEMP/zenit-upload.p12"
echo "Pronto: Zenit.apk e Zenit.aab (versão $VER, código $CODE)"
