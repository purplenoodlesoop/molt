package org.purplenoodlesoop.molt

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build

internal const val TAG = "molt"

/** The release of this app in a document, if the keys that the app pins signed it. */
internal fun Context.read(document: ByteArray): Release {
    val info = packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA)
    val pin = info.metaData?.getString("molt.key").orEmpty()
    if (!Regex("[0-9a-f]{64}").matches(pin)) throw Refused("no key is pinned")
    val release = Release.read(document, pin)
    if (release.platform != "android" || release.app != packageName) {
        throw Refused("a release of something else")
    }
    return release
}

internal fun Context.installed(app: String = packageName): Long =
    packageManager.getPackageInfo(app, 0).code

internal val PackageInfo.code: Long
    get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        longVersionCode
    } else {
        @Suppress("DEPRECATION")
        versionCode.toLong()
    }
