#!/usr/bin/env python3
"""CI 脚本：将 flutter create 生成的 Android 工程改造为可运行 Termux 前缀的环境。

1) targetSdk 固定为 27。自 targetSdk 28 起，应用被划入收紧后的 SELinux 域
   （untrusted_app），不允许执行应用数据目录内的文件；前缀里的 bash/node 都在
   应用数据目录，执行时会 Permission denied。Termux 长期使用 targetSdk 27，
   对应 untrusted_app_27 域。
2) 关闭 jniLibs 压缩，部分插件的 .so 需要以未压缩形式打包。
"""
import glob
import re
import sys


LINT_GROOVY = """
    lint {
        checkReleaseBuilds false
        abortOnError false
    }
"""

LINT_KTS = """
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }
"""


def pin_compile_sdk():
    """部分插件对 android-35 资源表兼容性不佳，统一固定为 34"""
    for path in glob.glob('android/app/build.gradle'):
        src = open(path, encoding='utf-8').read()
        out = re.sub(r'compileSdkVersion\s+flutter\.compileSdkVersion', 'compileSdkVersion 34', src)
        out = re.sub(r'compileSdk\s*=\s*flutter\.compileSdkVersion', 'compileSdk = 34', out)
        if out != src:
            open(path, 'w', encoding='utf-8').write(out)
            print('compileSdk 已锁 34')


def disable_verify_resources():
    """flutter_pty 的 verifyReleaseResources 在 android-35 下会失败，予以跳过"""
    path = 'android/build.gradle'
    try:
        src = open(path, encoding='utf-8').read()
    except FileNotFoundError:
        path = 'android/build.gradle.kts'
        src = open(path, encoding='utf-8').read()
    if 'verifyReleaseResources' in src:
        return
    block = """
subprojects {
    tasks.configureEach { t ->
        if (t.name == 'verifyReleaseResources') {
            t.enabled = false
        }
    }
}
"""
    open(path, 'a', encoding='utf-8').write(block)
    print('已关闭 verifyReleaseResources')


def add_accessibility_strings():
    """给无障碍服务写说明文案。

    系统设置页会把这段描述展示给用户；缺了这个字符串，服务在设置里显示为无描述，
    用户很难判断该不该开启。已有同名资源就跳过。
    """
    import os
    path = 'android/app/src/main/res/values/strings.xml'
    desc = '允许鲸坞读取屏幕内容并执行点按、滑动与返回，用于把手机操作交给引擎。只在开启期间生效，可随时关闭。'
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if not os.path.exists(path):
        open(path, 'w', encoding='utf-8').write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<resources>\n'
            '    <string name="whaledock_accessibility_desc">%s</string>\n'
            '</resources>\n' % desc
        )
        print('已写无障碍说明字符串')
        return
    src = open(path, encoding='utf-8').read()
    if 'whaledock_accessibility_desc' in src:
        print('无障碍说明字符串已存在')
        return
    src = src.replace(
        '</resources>',
        '    <string name="whaledock_accessibility_desc">%s</string>\n</resources>' % desc,
        1,
    )
    open(path, 'w', encoding='utf-8').write(src)
    print('已补无障碍说明字符串')


def add_maven_mirrors():
    """给 Gradle 加国内镜像。

    Maven Central 对 CI 出口 IP 会限流（429），构建会随机失败在下载 AGP 依赖上。
    镜像放在前面、官方源留在后面做兜底，不影响依赖来源的可信度校验。
    """
    mirrors = (
        "        maven { url 'https://maven.aliyun.com/repository/public' }\n"
        "        maven { url 'https://maven.aliyun.com/repository/google' }\n"
        "        maven { url 'https://maven.aliyun.com/repository/gradle-plugin' }\n"
    )
    touched = 0
    for path in ('android/build.gradle', 'android/settings.gradle'):
        try:
            src = open(path, encoding='utf-8').read()
        except FileNotFoundError:
            continue
        if 'maven.aliyun.com' in src:
            continue
        if 'repositories {' not in src:
            continue
        src = src.replace('repositories {\n', 'repositories {\n' + mirrors)
        open(path, 'w', encoding='utf-8').write(src)
        touched += 1
    if touched:
        print('已加 Maven 镜像：%d 个 Gradle 文件' % touched)
    else:
        print('Maven 镜像无需改动')


def patch_lint():
    """release 构建会执行 lint，targetSdk 27 会被判为致命错误，故关闭"""
    for path in glob.glob('android/app/build.gradle'):
        src = open(path, encoding='utf-8').read()
        if 'checkReleaseBuilds' in src:
            continue
        idx = src.find('android {')
        if idx < 0:
            continue
        insert_at = src.find('\n', idx) + 1
        src = src[:insert_at] + LINT_GROOVY + src[insert_at:]
        open(path, 'w', encoding='utf-8').write(src)
        print('lint patched:', path)
    for path in glob.glob('android/app/build.gradle.kts'):
        src = open(path, encoding='utf-8').read()
        if 'checkReleaseBuilds' in src:
            continue
        idx = src.find('android {')
        if idx < 0:
            continue
        insert_at = src.find('\n', idx) + 1
        src = src[:insert_at] + LINT_KTS + src[insert_at:]
        open(path, 'w', encoding='utf-8').write(src)
        print('lint patched:', path)


def patch_gradle():
    changed = []
    files = glob.glob('android/app/build.gradle') + glob.glob('android/app/build.gradle.kts')
    patterns = [
        (r'targetSdkVersion\s+flutter\.targetSdkVersion', 'targetSdkVersion 27'),
        (r'targetSdk\s*=\s*flutter\.targetSdkVersion', 'targetSdk = 27'),
        (r'targetSdkVersion\s+\d+', 'targetSdkVersion 27'),
        (r'targetSdk\s*=\s*\d+', 'targetSdk = 27'),
    ]
    for path in files:
        src = open(path, encoding='utf-8').read()
        out = src
        for pat, rep in patterns:
            out = re.sub(pat, rep, out)
        if out != src:
            open(path, 'w', encoding='utf-8').write(out)
            changed.append(path)
    print('patched:', changed or 'none')
    found = False
    for path in files:
        for line in open(path, encoding='utf-8'):
            if 'targetSdk' in line and not line.strip().startswith('//'):
                print('  %s: %s' % (path, line.strip()))
                found = True
    if not found:
        print('警告：没有找到 targetSdk 配置行')
        return 1
    return 0



def allow_cleartext():
    """工作台需要加载 http://127.0.0.1 的 WebUI，targetSdk 28 起默认禁止明文流量（27 同样需要开启），
    这里给 application 打上 usesCleartextTraffic，并允许本机明文"""
    for path in glob.glob('android/app/src/main/AndroidManifest.xml'):
        src = open(path, encoding='utf-8').read()
        if 'usesCleartextTraffic' in src:
            print('cleartext 已允许')
            return
        out = src.replace('<application', '<application\n        android:usesCleartextTraffic="true"', 1)
        if out == src:
            print('警告：没找到 <application，cleartext 未设置')
            return
        open(path, 'w', encoding='utf-8').write(out)
        print('已允许明文流量（本地 WebUI 需要）')


def add_signing():
    """接入固定签名。

    未配置签名时，Gradle 会给每个构建自动生成一把随机 debug 钥匙，导致每个包的
    签名都不同，用户无法覆盖升级。这里改用仓库内的固定钥匙，钥匙由
    tools/install_keystore.sh 在构建前还原。
    """
    import os
    alias = os.environ.get('KS_ALIAS', 'whaledock')
    password = os.environ.get('KS_PASSWORD', '')
    ks_file = os.environ.get('KS_FILE', 'whaledock.p12')
    if not password:
        print('警告：未提供 KS_PASSWORD，跳过签名配置')
        return

    groovy_block = """
    signingConfigs {
        release {
            storeFile file("%s")
            storePassword "%s"
            keyAlias "%s"
            keyPassword "%s"
        }
    }
""" % (ks_file, password, alias, password)
    kts_block = """
    signingConfigs {
        create("release") {
            storeFile = file("%s")
            storePassword = "%s"
            keyAlias = "%s"
            keyPassword = "%s"
        }
    }
""" % (ks_file, password, alias, password)

    # 判据用自己写的标记，不能用「源码里出现过 signingConfigs」：
    # Flutter 模板的 release 块本身写着 `signingConfig = signingConfigs.debug`，
    # 子串判断会命中它，于是整个补丁被跳过，包继续用每个构建随机生成的 debug 钥匙，
    # 而 CI 里那条 grep 断言也会因为这句而假绿
    marker = '// whaledock-fixed-signing'

    for path in glob.glob('android/app/build.gradle'):
        src = open(path, encoding='utf-8').read()
        if marker in src:
            print('签名配置此前已接入', path)
            continue
        # 模板若已自带 signingConfigs 块就不要再插一个，否则 Gradle 会报重复定义
        if 'signingConfigs {' not in src:
            src = src.replace('android {', 'android {' + groovy_block + marker, 1)
        src = src.replace('signingConfig signingConfigs.debug',
                          'signingConfig signingConfigs.release')
        src = src.replace('signingConfig = signingConfigs.debug',
                          'signingConfig = signingConfigs.release')
        if 'signingConfigs.release' not in src:
            print('FAIL: 没能把 release 构建类型指向固定签名，打出来的包会带随机签名')
            raise SystemExit(1)
        open(path, 'w', encoding='utf-8').write(src)
        print('签名已接入:', path)

    for path in glob.glob('android/app/build.gradle.kts'):
        src = open(path, encoding='utf-8').read()
        if marker in src:
            print('签名配置此前已接入', path)
            continue
        if 'signingConfigs {' not in src:
            src = src.replace('android {', 'android {' + kts_block + marker, 1)
        src = src.replace('signingConfig = signingConfigs.getByName("debug")',
                          'signingConfig = signingConfigs.getByName("release")')
        src = src.replace('signingConfig = signingConfigs.debug',
                          'signingConfig = signingConfigs.getByName("release")')
        if 'signingConfigs.getByName("release")' not in src:
            print('FAIL: 没能把 release 构建类型指向固定签名')
            raise SystemExit(1)
        open(path, 'w', encoding='utf-8').write(src)
        print('签名已接入:', path)


def add_internet_permission():
    """补充网络权限。

    flutter create 生成的 release 清单不含 INTERNET 权限（该权限只写在 debug 与
    profile 清单里）。缺少它时，应用内所有网络访问都会被拒绝：余额查询、工作台加载
    127.0.0.1 的 WebUI、插件市场搜索，以及容器内进程的下载全部失败。
    """
    for path in glob.glob('android/app/src/main/AndroidManifest.xml'):
        src = open(path, encoding='utf-8').read()
        if 'android.permission.POST_NOTIFICATIONS' in src:
            print('网络与通知权限已存在')
            return
        # 通知与前台服务：任务完成提示「鲸鲸已工作完毕」，并让引擎在后台不被冻结。
        # 不需要外部存储权限：文件都在应用私有目录，导出走系统选择器
        out = src.replace(
            '<application',
            '<uses-permission android:name="android.permission.INTERNET"/>\n'
            '    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>\n'
            '    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>\n'
            '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>\n'
            '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC"/>\n'
            '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE"/>\n'
            '    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>\n'
            '    <uses-permission android:name="android.permission.WAKE_LOCK"/>\n'
            '    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>\n'
            '    <uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW"/>\n'
            '    <uses-permission android:name="android.permission.RECORD_AUDIO"/>\n'
            '    <application',
            1,
        )
        if out == src:
            print('警告：未找到 <application，INTERNET 权限未添加')
            return
        # 任务期间的前台服务：manifest 里必须声明，否则 startForegroundService 会抛
        if 'WorkService' not in out:
            out = out.replace(
                '</application>',
                '    <service\n'
                '        android:name=".WorkService"\n'
                '        android:exported="false"\n'
                '        android:foregroundServiceType="dataSync" />\n'
                '</application>',
                1,
            )
        # 开机自启：引擎常驻服务
        if 'BootReceiver' not in out:
            out = out.replace(
                '    </application>',
                '    <receiver\n'
                '        android:name=".BootReceiver"\n'
                '        android:exported="false">\n'
                '        <intent-filter>\n'
                '            <action android:name="android.intent.action.BOOT_COMPLETED" />\n'
                '        </intent-filter>\n'
                '    </receiver>\n'
                '    </application>',
                1,
            )
        # 导出文件分享用的 FileProvider
        if 'androidx.core.content.FileProvider' not in out:
            out = out.replace(
                '</application>',
                '    <provider\n'
                '        android:name="androidx.core.content.FileProvider"\n'
                '        android:authorities="${applicationId}.fileprovider"\n'
                '        android:exported="false"\n'
                '        android:grantUriPermissions="true">\n'
                '        <meta-data\n'
                '            android:name="android.support.FILE_PROVIDER_PATHS"\n'
                '            android:resource="@xml/file_paths" />\n'
                '    </provider>\n'
                '</application>',
                1,
            )
        # 手机操控：无障碍服务（只有用户去系统设置里开启后才生效）
        if 'PhoneControlService' not in out:
            out = out.replace(
                '</application>',
                '    <service\n'
                '        android:name=".PhoneControlService"\n'
                '        android:exported="false"\n'
                '        android:permission="android.permission.BIND_ACCESSIBILITY_SERVICE">\n'
                '        <intent-filter>\n'
                '            <action android:name="android.accessibilityservice.AccessibilityService" />\n'
                '        </intent-filter>\n'
                '        <meta-data\n'
                '            android:name="android.accessibilityservice"\n'
                '            android:resource="@xml/whaledock_accessibility" />\n'
                '    </service>\n'
                '</application>',
                1,
            )
        # 宠物应用外显示：悬浮窗服务
        if 'PetOverlayService' not in out:
            out = out.replace(
                '</application>',
                '    <service\n'
                '        android:name=".PetOverlayService"\n'
                '        android:exported="false"\n'
                '        android:foregroundServiceType="dataSync" />\n'
                '</application>',
                1,
            )
        # 引擎前台 Service：独立进程，App 界面死掉它还在，下次打开只做重连
        if 'DshEngineService' not in out:
            out = out.replace(
                '</application>',
                '    <service\n'
                '        android:name=".DshEngineService"\n'
                '        android:exported="false"\n'
                '        android:process=":engine"\n'
                '        android:foregroundServiceType="specialUse"\n'
                '        android:stopWithTask="false">\n'
                '        <property\n'
                '            android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"\n'
                '            android:value="Runs the local DSH engine for this app" />\n'
                '    </service>\n'
                '</application>',
                1,
            )
        open(path, 'w', encoding='utf-8').write(out)
        print('已补充 INTERNET 权限与前台服务声明')


if __name__ == '__main__':
    rc = patch_gradle()
    add_accessibility_strings()
    add_maven_mirrors()
    patch_lint()
    pin_compile_sdk()
    allow_cleartext()
    add_internet_permission()
    add_signing()
    disable_verify_resources()
    sys.exit(rc)
