import glob
import os
import re

# ---------------- Android manifest
mf = "android/app/src/main/AndroidManifest.xml"
s = open(mf, encoding="utf-8").read()
perms = """    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
    <uses-permission android:name="android.permission.ACCESS_BACKGROUND_LOCATION"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.WAKE_LOCK"/>
    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>
"""
if "ACCESS_BACKGROUND_LOCATION" not in s:
    s = s.replace("<application", perms + "    <application", 1)
s = re.sub(r'android:label="[^"]*"', 'android:label="حضور المعهد"', s, count=1)
open(mf, "w", encoding="utf-8").write(s)

# ---------------- Android gradle: core library desugaring
for path in glob.glob("android/app/build.gradle*"):
    g = open(path, encoding="utf-8").read()
    if "desugar_jdk_libs" in g:
        continue
    if path.endswith(".kts"):
        g = re.sub(r"compileOptions\s*\{",
                   "compileOptions {\n        isCoreLibraryDesugaringEnabled = true", g, count=1)
        g += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'
    else:
        g = re.sub(r"compileOptions\s*\{",
                   "compileOptions {\n        coreLibraryDesugaringEnabled true", g, count=1)
        g += "\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'\n}\n"
    open(path, "w", encoding="utf-8").write(g)

# ---------------- iOS Info.plist
plist = "ios/Runner/Info.plist"
if os.path.exists(plist):
    p = open(plist, encoding="utf-8").read()
    if "NSLocationAlwaysAndWhenInUseUsageDescription" not in p:
        add = """	<key>NSLocationWhenInUseUsageDescription</key>
	<string>علشان أعرف إنت في المعهد ولا بره.</string>
	<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>
	<string>علشان أفكرك بالتسجيل حتى لو التطبيق مقفول.</string>
	<key>UIBackgroundModes</key>
	<array>
		<string>location</string>
	</array>
"""
        p = p.replace("</dict>\n</plist>", add + "</dict>\n</plist>", 1)
        open(plist, "w", encoding="utf-8").write(p)

# ---------------- disable lint-vital (crashes on some plugins in CI)
for rb in glob.glob("android/build.gradle*"):
    b = open(rb, encoding="utf-8").read()
    b += "\nsubprojects {\n    tasks.configureEach {\n        if (name.startsWith(\"lintVital\")) {\n            enabled = false\n        }\n    }\n}\n"
    open(rb, "w", encoding="utf-8").write(b)

print("patched")
