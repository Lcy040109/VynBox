package com.appshub.bettbox.core

import androidx.annotation.Keep

@Keep
interface ConcordHost {
    fun protect(fd: Int): Boolean
    fun resolveUid(protocol: Int, source: String, target: String): Int
    fun resolvePackage(uid: Int): String
}

@Keep
interface ConcordSessionCallback {
    fun onMessage(payload: ByteArray): Boolean
}
