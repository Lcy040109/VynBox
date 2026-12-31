package com.appshub.bettbox.plugins

import android.os.Build
import android.system.Os
import android.system.OsConstants
import com.appshub.bettbox.BettboxApplication
import com.appshub.bettbox.core.Core
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.MessageDigest
import java.util.UUID
import kotlin.concurrent.thread

/** Only PackageManager-installed ARM64 executables are eligible. Never run profile paths. */
object PackagedBackend {
    const val DEFAULT = "mihomo"
    private val app get() = BettboxApplication.getAppContext()
    private val prefs get() = app.getSharedPreferences("vpn_backend", 0)
    private val dir get() = File(app.noBackupFilesDir, "backend").apply { mkdirs() }
    private val assets = mapOf(
        "sing-box" to ("libsingbox.so" to "d3f7a6f539f1991317f7be8947cecc2a36a868cd55c191df48eb367865df7c2a"),
        "xray-core" to ("libxray.so" to "dbfe83c136ebb58635f5ad4e21d1df077473aa6fc4bfa1b7ee193516d0af8255"),
        "mihomo-smart" to ("libsmart.so" to "8595b3f353444d58e33548d93b89c00e563504c8c2a486a0360b214c7d878e88")
    )
    private data class Plan(
        val kind: String,
        val file: File,
        val port: Int,
        val key: String,
        val ctlPort: Int = 0,
    )
    private var child: Process? = null
    private var current: Plan? = null
    private fun resolveInitialSelected(): String {
        val saved = prefs.getString("kind", null)
        val migratedV130 = prefs.getBoolean("v130_concord_default", false)
        if (!migratedV130 && ConcordNativeBackend.isAvailable()) {
            prefs.edit().putBoolean("v130_concord_default", true).apply()
            if (saved == null || saved == DEFAULT) {
                prefs.edit().putString("kind", "concord").apply()
                return "concord"
            }
        }
        return saved ?: if (ConcordNativeBackend.isAvailable()) "concord" else DEFAULT
    }

    @Volatile var selected = resolveInitialSelected()
        private set
    val external get() = selected != DEFAULT

    init {
        if (external) check(Core.setBackend(-1, ""))
    }

    private fun executable(kind: String): File {
        val (name, sha) = assets.getValue(kind)
        check(kind != "sing-box" || Os.sysconf(OsConstants._SC_PAGESIZE) == 4096L)
        val file = File(app.applicationInfo.nativeLibraryDir, name)
        check(file.canExecute())
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { input ->
            val buf = ByteArray(65536)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        check(md.digest().joinToString("") { "%02x".format(it) } == sha)
        return file
    }

    private fun alive(process: Process) = runCatching { process.exitValue() }.isFailure
    @Volatile private var recoveryFailed = false
    @Synchronized fun healthy(): Boolean {
        if (recoveryFailed) return false
        if (!external) return true
        if (selected == "concord") return current?.kind == "concord" && ConcordNativeBackend.isRunning
        return current?.kind == selected && child?.let(::alive) == true
    }

    fun inventory(): Map<String, Any> {
        val available = assets.keys.filter { runCatching { executable(it) }.isSuccess }.toMutableList()
        val hashes = assets.mapValues { it.value.second }.toMutableMap()
        val sizes = assets.mapValues { File(app.applicationInfo.nativeLibraryDir, it.value.first).length() }.toMutableMap()
        if (ConcordNativeBackend.isAvailable()) {
            available.add("concord")
            hashes["concord"] = ConcordNativeBackend.sha256Hex()
            sizes["concord"] = ConcordNativeBackend.nativeLibFile().length()
        }
        return mapOf(
            "selected" to selected,
            "available" to available,
            "hashes" to hashes,
            "sizes" to sizes,
            "installedAt" to File(app.applicationInfo.sourceDir).lastModified(),
            "running" to (com.appshub.bettbox.GlobalState.currentRunState == com.appshub.bettbox.RunState.START),
            "healthy" to VpnPlugin.ready
        )
    }

    private fun sanitizeDiag(raw: String, maxLen: Int = 260): String {
        val cleaned = raw
            .replace(Regex("https?://\\S+"), "<url>")
            .replace(Regex("(?i)(password|secret|token|key|uuid)\\s*[:=]\\s*\\S+"), "$1=<redacted>")
            .replace(Regex("\\s+"), " ")
            .trim()
        return if (cleaned.length > maxLen) cleaned.take(maxLen) + "…" else cleaned
    }

    private fun isSummaryFailureLine(line: String): Boolean {
        val lower = line.lowercase()
        return lower.contains("configuration file") && lower.contains("test failed")
    }

    private val plainYamlKey = Regex("^[A-Za-z0-9_-]+$")
    private val lineColRegex = Regex("(?i)line\\s+(\\d+)(?:\\s*[,:]?\\s*col(?:umn)?\\s*(\\d+))?")

    /**
     * Quotes a string as a YAML 1.2 / gopkg.in/yaml.v3 double-quoted scalar.
     * Crucially NEVER escapes '/' as '\/' (unlike Android org.json.JSONObject.toString(),
     * which triggers `yaml: found unknown escape character` in Mihomo Smart).
     */
    private fun quoteYamlString(value: String): String {
        val sb = StringBuilder(value.length + 2)
        sb.append('"')
        for (ch in value) {
            val code = ch.code
            when (ch) {
                '\\' -> sb.append("\\\\")
                '"' -> sb.append("\\\"")
                '\b' -> sb.append("\\b")
                '\u000C' -> sb.append("\\f")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                '\u0085' -> sb.append("\\N")
                '\u2028' -> sb.append("\\L")
                '\u2029' -> sb.append("\\P")
                else -> if (code < 0x20 || code == 0x7F) {
                    sb.append("\\x%02x".format(code))
                } else {
                    sb.append(ch)
                }
            }
        }
        sb.append('"')
        return sb.toString()
    }

    private fun isYamlInline(value: Any?): Boolean = when (value) {
        null, JSONObject.NULL, is Boolean, is Number, is String -> true
        is JSONArray -> value.length() == 0
        is JSONObject -> value.length() == 0
        else -> true
    }

    private fun formatYamlInline(value: Any?): String = when (value) {
        null, JSONObject.NULL -> "null"
        is Boolean -> if (value) "true" else "false"
        is Double -> if (!value.isFinite()) "null" else if (value == kotlin.math.floor(value) && kotlin.math.abs(value) < 9e15) value.toLong().toString() else value.toString()
        is Number -> value.toString()
        is String -> quoteYamlString(value)
        is JSONArray -> "[]"
        is JSONObject -> "{}"
        else -> quoteYamlString(value.toString())
    }

    private fun formatYamlKey(key: String): String =
        if (key.isNotEmpty() && plainYamlKey.matches(key)) key else quoteYamlString(key)

    private fun writeYamlNode(sb: StringBuilder, value: Any?, indent: Int) {
        val pad = " ".repeat(indent)
        if (isYamlInline(value)) {
            sb.append(pad).append(formatYamlInline(value)).append('\n')
            return
        }
        when (value) {
            is JSONObject -> {
                val keys = value.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    val v = value.opt(key)
                    val fk = formatYamlKey(key)
                    if (isYamlInline(v)) {
                        sb.append(pad).append(fk).append(": ").append(formatYamlInline(v)).append('\n')
                    } else {
                        sb.append(pad).append(fk).append(":\n")
                        writeYamlNode(sb, v, indent + 2)
                    }
                }
            }
            is JSONArray -> {
                for (i in 0 until value.length()) {
                    val item = value.opt(i)
                    if (isYamlInline(item)) {
                        sb.append(pad).append("- ").append(formatYamlInline(item)).append('\n')
                    } else if (item is JSONObject) {
                        val keys = item.keys()
                        var first = true
                        while (keys.hasNext()) {
                            val key = keys.next()
                            val v = item.opt(key)
                            val fk = formatYamlKey(key)
                            val prefix = if (first) "$pad- " else "$pad  "
                            first = false
                            if (isYamlInline(v)) {
                                sb.append(prefix).append(fk).append(": ").append(formatYamlInline(v)).append('\n')
                            } else {
                                sb.append(prefix).append(fk).append(":\n")
                                writeYamlNode(sb, v, indent + 4)
                            }
                        }
                    } else {
                        sb.append(pad).append("-\n")
                        writeYamlNode(sb, item, indent + 2)
                    }
                }
            }
        }
    }

    private fun renderYamlDocument(obj: JSONObject): String {
        val sb = StringBuilder(4096)
        writeYamlNode(sb, obj, 0)
        return sb.toString()
    }

    /**
     * Strict RFC-8259 JSON serializer that NEVER escapes '/' as '\/'
     * (replaces org.json.JSONObject.toString()).
     */
    private fun quoteJsonString(value: String): String {
        val sb = StringBuilder(value.length + 2)
        sb.append('"')
        for (ch in value) {
            val code = ch.code
            when (ch) {
                '\\' -> sb.append("\\\\")
                '"' -> sb.append("\\\"")
                '\b' -> sb.append("\\b")
                '\u000C' -> sb.append("\\f")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                else -> if (code < 0x20) {
                    sb.append("\\u%04x".format(code))
                } else {
                    sb.append(ch)
                }
            }
        }
        sb.append('"')
        return sb.toString()
    }

    private fun writeJsonValue(sb: StringBuilder, value: Any?) {
        when (value) {
            null, JSONObject.NULL -> sb.append("null")
            is Boolean -> sb.append(if (value) "true" else "false")
            is Double -> sb.append(if (!value.isFinite()) "null" else if (value == kotlin.math.floor(value) && kotlin.math.abs(value) < 9e15) value.toLong().toString() else value.toString())
            is Number -> sb.append(value.toString())
            is String -> sb.append(quoteJsonString(value))
            is JSONArray -> {
                sb.append('[')
                for (i in 0 until value.length()) {
                    if (i > 0) sb.append(',')
                    writeJsonValue(sb, value.opt(i))
                }
                sb.append(']')
            }
            is JSONObject -> {
                sb.append('{')
                val keys = value.keys()
                var first = true
                while (keys.hasNext()) {
                    if (!first) sb.append(',')
                    first = false
                    val k = keys.next()
                    sb.append(quoteJsonString(k)).append(':')
                    writeJsonValue(sb, value.opt(k))
                }
                sb.append('}')
            }
            else -> sb.append(quoteJsonString(value.toString()))
        }
    }

    private fun renderJsonDocument(obj: JSONObject): String {
        val sb = StringBuilder(4096)
        writeJsonValue(sb, obj)
        return sb.toString()
    }

    private fun formatPrecheckError(plan: Plan, detail: String, exitCode: Int): String {
        val match = lineColRegex.find(detail)
        val lineNo = match?.groupValues?.getOrNull(1)?.toIntOrNull()
        val colNo = match?.groupValues?.getOrNull(2)?.toIntOrNull()
        val loc = buildString {
            append(plan.kind)
            append(" | 来源:")
            append(plan.file.name)
            if (lineNo != null) {
                append(" | 第").append(lineNo).append("行")
                if (colNo != null) append("第").append(colNo).append("列")
            }
        }
        val snippet = if (lineNo != null && lineNo >= 1) {
            runCatching {
                val lines = plan.file.readLines(Charsets.UTF_8)
                lines.getOrNull(lineNo - 1)?.let { sanitizeDiag(it, 72) }
            }.getOrNull()?.takeIf { it.isNotEmpty() }?.let { " [内容: $it]" } ?: ""
        } else ""
        return if (detail.isNotEmpty()) {
            "配置预检失败 [$loc]：$detail$snippet"
        } else {
            "配置预检失败 [$loc]（退出码 $exitCode）"
        }
    }

    private fun spawn(plan: Plan, checkOnly: Boolean, diagOut: StringBuilder? = null): Pair<Process, Thread> {
        val path = plan.file.absolutePath
        val args = when (plan.kind) {
            "sing-box" -> listOf(if (checkOnly) "check" else "run", "-c", path)
            "xray-core" -> listOf("run") + (if (checkOnly) listOf("-test") else emptyList()) + listOf("-c", path)
            "mihomo-smart" -> listOf("-d", dir.absolutePath) + (if (checkOnly) listOf("-t") else emptyList()) + listOf("-f", path)
            else -> error("Unknown core")
        }
        val proc = ProcessBuilder(listOf(executable(plan.kind).absolutePath) + args)
            .directory(dir).redirectErrorStream(true).start()
        val reader = thread(isDaemon = true, name = "core-output") {
            // Drain stream; capture real error/fatal lines (ignoring bare "test failed" trailer).
            runCatching { proc.inputStream.bufferedReader().useLines { lines ->
                val errorLines = ArrayList<String>()
                var summaryLine = ""
                var lastLine = ""
                for (line in lines) {
                    if (diagOut != null && line.isNotBlank()) {
                        lastLine = line
                        if (isSummaryFailureLine(line)) {
                            summaryLine = line
                            continue
                        }
                        if (line.contains("error", ignoreCase = true) ||
                            line.contains("fatal", ignoreCase = true) ||
                            line.contains("panic", ignoreCase = true) ||
                            line.contains("invalid", ignoreCase = true) ||
                            line.contains("failed", ignoreCase = true)) {
                            if (!errorLines.contains(line) && errorLines.size < 3) errorLines.add(line)
                        }
                    }
                }
                if (diagOut != null) {
                    val chosen = when {
                        errorLines.isNotEmpty() -> errorLines.joinToString(" | ")
                        summaryLine.isNotEmpty() -> summaryLine
                        else -> lastLine
                    }
                    if (chosen.isNotEmpty()) synchronized(diagOut) { diagOut.append(sanitizeDiag(chosen)) }
                }
            } }
        }
        return proc to reader
    }

    private fun terminate(proc: Process) {
        proc.destroy()
        repeat(30) { if (!alive(proc)) return; Thread.sleep(40) }
        if (Build.VERSION.SDK_INT >= 26) proc.destroyForcibly() else proc.destroy()
        repeat(25) { if (!alive(proc)) return; Thread.sleep(40) }
        check(!alive(proc))
    }

    private fun copyTreeIfNewer(srcDir: File, dstDir: File, depth: Int = 0) {
        if (depth > 3 || !srcDir.isDirectory) return
        dstDir.mkdirs()
        val children = srcDir.listFiles() ?: return
        for (child in children) {
            val target = File(dstDir, child.name)
            if (child.isDirectory) {
                copyTreeIfNewer(child, target, depth + 1)
            } else if (child.isFile && child.length() in 1..(16 * 1024 * 1024)) {
                if (!target.exists() || target.length() != child.length() || target.lastModified() < child.lastModified()) {
                    runCatching { child.copyTo(target, overwrite = true) }
                }
            }
        }
    }

    private fun syncGeoAssets() {
        val sources = listOf(
            app.filesDir,
            File(app.filesDir.parentFile, "app_flutter"),
            File(app.filesDir, "profiles")
        )
        val names = listOf(
            "geoip.metadb", "GeoIP.dat", "GeoSite.dat", "ASN.mmdb",
            "Country.mmdb", "bundle.mrs", "Model.bin"
        )
        for (name in names) {
            val dst = File(dir, name)
            val src = sources.map { File(it, name) }.firstOrNull { it.isFile && it.length() > 0 } ?: continue
            if (!dst.exists() || dst.length() != src.length() || dst.lastModified() < src.lastModified()) {
                runCatching { src.copyTo(dst, overwrite = true) }
            }
        }
        if (!File(dir, "Country.mmdb").let { it.isFile && it.length() > 0 }) {
            val metadb = File(dir, "geoip.metadb")
            if (metadb.isFile && metadb.length() > 0) {
                runCatching { metadb.copyTo(File(dir, "Country.mmdb"), overwrite = true) }
            }
        }
        for (sub in listOf("ruleset", "rule_provider", "proxies", "providers", "profiles")) {
            val srcSub = sources.map { File(it, sub) }.firstOrNull { it.isDirectory } ?: continue
            copyTreeIfNewer(srcSub, File(dir, sub))
        }
    }

    private fun prepare(kind: String, source: String): Plan {
        if (kind == "mihomo-smart" || kind == "concord") syncGeoAssets()
        val key = UUID.randomUUID().toString()
        val port = ServerSocket().use {
            it.bind(InetSocketAddress("127.0.0.1", 0))
            it.localPort
        }
        val ctlPort = if (kind == "mihomo-smart") {
            ServerSocket().use {
                it.bind(InetSocketAddress("127.0.0.1", 0))
                it.localPort
            }
        } else 0
        val config = JSONObject(source)
        val user = JSONObject().put("username","vyn").put("password",key)
        when (kind) {
            "sing-box" -> config.put("inbounds", JSONArray().put(JSONObject()
                .put("type","socks").put("tag","mixed-in").put("listen","127.0.0.1")
                .put("listen_port",port).put("users",JSONArray().put(user))))
            "xray-core" -> {
                val account = JSONObject().put("user","vyn").put("pass",key)
                val settings = JSONObject().put("udp",true).put("auth","password")
                    .put("accounts",JSONArray().put(account))
                config.put("inbounds", JSONArray().put(JSONObject().put("protocol","socks")
                    .put("tag","socks-in").put("listen","127.0.0.1").put("port",port).put("settings",settings)))
            }
            "mihomo-smart" -> {
                for (drop in listOf(
                    "port", "mixed-port", "redir-port", "tproxy-port", "listeners", "tun",
                    "external-controller", "external-controller-tls", "external-controller-unix",
                    "external-controller-pipe", "external-ui", "external-ui-name", "external-ui-url",
                    "secret", "bind-address"
                )) {
                    config.remove(drop)
                }
                config.optJSONObject("dns")?.let { dns ->
                    dns.remove("listen")
                    if (dns.optString("enhanced-mode").equals("fake-ip", ignoreCase = true)) {
                        dns.remove("enhanced-mode")
                        dns.remove("fake-ip-range")
                        dns.remove("fake-ip-filter")
                        dns.remove("fake-ip-filter-mode")
                    }
                    if (dns.optBoolean("respect-rules", false)) {
                        val psns = dns.optJSONArray("proxy-server-nameserver")
                        if (psns == null || psns.length() == 0) {
                            val fallback = dns.optJSONArray("default-nameserver")
                                ?.takeIf { it.length() > 0 }
                                ?: dns.optJSONArray("nameserver")?.takeIf { it.length() > 0 }
                                ?: JSONArray().put("223.5.5.5").put("119.29.29.29")
                            dns.put("proxy-server-nameserver", fallback)
                        }
                    }
                }
                config.optJSONObject("ntp")?.put("write-to-system", false)
                val hasModelBin = File(dir, "Model.bin").let { it.isFile && it.length() > 0 }
                config.optJSONArray("proxy-groups")?.let { groups ->
                    for (i in 0 until groups.length()) {
                        val g = groups.optJSONObject(i) ?: continue
                        if (!hasModelBin && g.optString("type").equals("smart", ignoreCase = true) &&
                            g.optBoolean("uselightgbm", false)) {
                            g.put("uselightgbm", false)
                        }
                    }
                }
                config.put("geodata-mode", false)
                config.put("geo-auto-update", false)
                config.put("lgbm-auto-update", false)
                config.put("external-controller", "127.0.0.1:$ctlPort")
                config.put("secret", key)
                config.put("socks-port",port).put("allow-lan",false)
                    .put("authentication",JSONArray().put("vyn:$key"))
            }
            "concord" -> {
                for (drop in listOf(
                    "port", "mixed-port", "redir-port", "tproxy-port", "listeners", "tun",
                    "external-controller", "external-controller-tls", "external-controller-unix",
                    "external-controller-pipe", "external-ui", "external-ui-name", "external-ui-url",
                    "external-doh-server", "iptables", "secret", "bind-address"
                )) {
                    config.remove(drop)
                }
                config.optJSONObject("dns")?.let { dns ->
                    dns.remove("listen")
                    if (dns.optString("enhanced-mode").equals("fake-ip", ignoreCase = true)) {
                        dns.remove("enhanced-mode")
                        dns.remove("fake-ip-range")
                        dns.remove("fake-ip-filter")
                        dns.remove("fake-ip-filter-mode")
                    }
                }
                config.optJSONArray("proxy-groups")?.let { groups ->
                    for (i in 0 until groups.length()) {
                        val g = groups.optJSONObject(i) ?: continue
                        if (g.optString("type").equals("smart", ignoreCase = true)) {
                            g.remove("uselightgbm")
                        }
                    }
                }
                config.put("geodata-mode", false)
                config.put("geo-auto-update", false)
                config.put("socks-port", port).put("allow-lan", false)
                    .put("authentication", JSONArray().put("vyn:$key"))
            }
            else -> error("Unknown core")
        }
        val ext = if (kind == "mihomo-smart" || kind == "concord") "yaml" else "json"
        val altA = "a.$ext"
        val altB = "b.$ext"
        val file = File(dir, if (current?.file?.name == altA) altB else altA)
        val rendered = if (kind == "mihomo-smart" || kind == "concord") {
            renderYamlDocument(config)
        } else {
            renderJsonDocument(config)
        }
        file.writeText(rendered, Charsets.UTF_8)
        val plan = Plan(kind, file, port, key, ctlPort)
        if (kind == "concord") {
            ConcordNativeBackend.validateProfile(dir, file)
            return plan
        }
        val diag = StringBuilder()
        val (proc, reader) = spawn(plan, true, diag)
        try {
            repeat(400) {
                if (!alive(proc)) {
                    val code = proc.exitValue()
                    if (code != 0) {
                        runCatching { reader.join(500) }
                        val detail = synchronized(diag) { diag.toString() }
                        error(formatPrecheckError(plan, detail, code))
                    }
                    return plan
                }
                Thread.sleep(50)
            }
            error("内核配置预检超时 [${plan.kind} | 来源:${plan.file.name}]，请检查订阅规则集或网络状态")
        } finally { if (alive(proc)) terminate(proc) }
    }

    private fun authenticate(plan: Plan) = Socket().use { s ->
        s.connect(InetSocketAddress("127.0.0.1",plan.port), 300)
        s.soTimeout = 500
        val out = s.getOutputStream()
        val input = s.getInputStream()
        out.write(byteArrayOf(5,1,2))
        check(input.read() == 5 && input.read() == 2)
        out.write(byteArrayOf(1,3) + "vyn".toByteArray() + byteArrayOf(plan.key.length.toByte()) + plan.key.toByteArray())
        check(input.read() == 1 && input.read() == 0)
    }

    private fun launch(plan: Plan, retry: Boolean = true) {
        if (plan.kind == "concord") {
            val dnsList = VpnPlugin.getCurrentDns()
                .split(",")
                .map { it.trim() }
                .filter { it.isNotEmpty() }
            ConcordNativeBackend.applyAndStart(
                homeDir = dir,
                yamlFile = plan.file,
                protectFn = VpnPlugin::protect,
                resolveUidFn = VpnPlugin::resolveUidForConcord,
                resolvePackageFn = VpnPlugin::resolvePackageForConcord,
                dnsServers = dnsList,
            )
            repeat(100) {
                if (runCatching { authenticate(plan) }.isSuccess) {
                    check(Core.setBackend(plan.port, plan.key))
                    current = plan
                    return
                }
                Thread.sleep(100)
            }
            ConcordNativeBackend.stop()
            error("Concord 启动后本机 SOCKS 握手超时")
        }
        val (proc, _) = spawn(plan, false)
        child = proc
        repeat(150) {
            check(alive(proc)) { "内核进程启动后提前退出" }
            if (runCatching { authenticate(plan) }.isSuccess && alive(proc)) {
                check(Core.setBackend(plan.port,plan.key))
                current = plan
                thread(isDaemon = true, name = "core-monitor") {
                    proc.waitFor()
                    synchronized(this) {
                        if (child === proc) {
                            Core.setBackend(-1,"")
                            child = null
                            if (retry && com.appshub.bettbox.GlobalState.currentRunState == com.appshub.bettbox.RunState.START) {
                                if (runCatching { launch(plan, false) }.isSuccess) {
                                    ServicePlugin.appWarn("VynBox", "内核异常退出后已重新启动。")
                                    return@synchronized
                                }
                                stop()
                            }
                            ServicePlugin.appError("VynBox", "代理内核异常退出，已阻断转发。")
                            ServicePlugin.notifyBackendBlocked()
                        }
                    }
                }
                return
            }
            Thread.sleep(100)
        }
        error("内核启动后本机 SOCKS 握手超时")
    }

    private fun smartControllerRequest(
        method: String,
        path: String,
        body: String? = null,
        timeoutMs: Int = 5000,
    ): Pair<Int, String> {
        val plan = current
        check(plan != null && plan.kind == "mihomo-smart" && plan.ctlPort > 0 && healthy()) {
            "Mihomo Smart 控制器未就绪"
        }
        val url = java.net.URL("http://127.0.0.1:${plan.ctlPort}$path")
        val conn = url.openConnection(java.net.Proxy.NO_PROXY) as java.net.HttpURLConnection
        try {
            conn.requestMethod = method
            conn.connectTimeout = timeoutMs
            conn.readTimeout = timeoutMs
            conn.useCaches = false
            conn.instanceFollowRedirects = false
            conn.setRequestProperty("Authorization", "Bearer ${plan.key}")
            if (body != null) {
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            }
            val code = conn.responseCode
            val stream = if (code in 200..399) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            return code to text
        } finally {
            runCatching { conn.disconnect() }
        }
    }

    fun proxyGroupsPayload(): Map<String, Any> {
        if (!healthy()) return emptyMap()
        if (selected == "concord" && ConcordNativeBackend.isRunning) {
            val raw = ConcordNativeBackend.getProxyGroupsJson()
            if (raw.isNotEmpty()) {
                return mapOf("source" to "concord-rpc", "payload" to raw)
            }
        }
        if (selected == "mihomo-smart" && current?.ctlPort?.let { it > 0 } == true) {
            val (code, body) = smartControllerRequest("GET", "/proxies", timeoutMs = 5000)
            if (code == 200 && body.isNotEmpty()) {
                return mapOf("source" to "clash-rest", "payload" to body)
            }
        }
        return emptyMap()
    }

    fun selectProxy(group: String, proxy: String): Boolean {
        if (!healthy()) return false
        if (selected == "concord" && ConcordNativeBackend.isRunning) {
            return ConcordNativeBackend.selectProxy(group, proxy)
        }
        if (selected == "mihomo-smart" && current?.ctlPort?.let { it > 0 } == true) {
            val encoded = java.net.URLEncoder.encode(group, "UTF-8").replace("+", "%20")
            val body = JSONObject().put("name", proxy).toString()
            val (code, _) = smartControllerRequest("PUT", "/proxies/$encoded", body = body, timeoutMs = 5000)
            return code == 200 || code == 204
        }
        return false
    }

    fun testDelay(proxy: String, url: String, timeoutMs: Int = 5000): Int {
        if (!healthy()) return -1
        if (selected == "concord" && ConcordNativeBackend.isRunning) {
            return ConcordNativeBackend.testDelay(proxy, url, timeoutMs)
        }
        if (selected == "mihomo-smart" && current?.ctlPort?.let { it > 0 } == true) {
            val encodedProxy = java.net.URLEncoder.encode(proxy, "UTF-8").replace("+", "%20")
            val encodedUrl = java.net.URLEncoder.encode(
                url.ifBlank { "https://www.gstatic.com/generate_204" },
                "UTF-8",
            )
            val safeTimeout = timeoutMs.coerceIn(1000, 15000)
            val (code, body) = smartControllerRequest(
                "GET",
                "/proxies/$encodedProxy/delay?url=$encodedUrl&timeout=$safeTimeout",
                timeoutMs = safeTimeout + 3000,
            )
            if (code == 200 && body.isNotEmpty()) {
                val delay = runCatching { JSONObject(body).optInt("delay", -1) }.getOrDefault(-1)
                return if (delay > 0) delay else -1
            }
            if (code == 404) {
                val (pCode, pBody) = smartControllerRequest("GET", "/providers/proxies", timeoutMs = 4000)
                if (pCode == 200 && pBody.isNotEmpty()) {
                    val provs = runCatching { JSONObject(pBody).optJSONObject("providers") }.getOrNull()
                    if (provs != null) {
                        val keys = provs.keys()
                        while (keys.hasNext()) {
                            val provName = keys.next()
                            val arr = provs.optJSONObject(provName)?.optJSONArray("proxies") ?: continue
                            var found = false
                            for (i in 0 until arr.length()) {
                                if (arr.optJSONObject(i)?.optString("name") == proxy) {
                                    found = true
                                    break
                                }
                            }
                            if (found) {
                                val encProv = java.net.URLEncoder.encode(provName, "UTF-8").replace("+", "%20")
                                val (hCode, hBody) = smartControllerRequest(
                                    "GET",
                                    "/providers/proxies/$encProv/$encodedProxy/healthcheck?url=$encodedUrl&timeout=$safeTimeout",
                                    timeoutMs = safeTimeout + 3000,
                                )
                                if (hCode == 200 && hBody.isNotEmpty()) {
                                    val d = runCatching { JSONObject(hBody).optInt("delay", -1) }.getOrDefault(-1)
                                    return if (d > 0) d else -1
                                }
                                return -1
                            }
                        }
                    }
                }
            }
            return -1
        }
        return -1
    }

    fun providersPayload(): Map<String, Any> {
        if (!healthy()) return emptyMap()
        if (selected == "concord" && ConcordNativeBackend.isRunning) {
            val raw = ConcordNativeBackend.getProvidersJson()
            if (raw.isNotEmpty()) {
                return mapOf("source" to "concord-rpc", "payload" to raw)
            }
        }
        if (selected == "mihomo-smart" && current?.ctlPort?.let { it > 0 } == true) {
            val pp = runCatching { smartControllerRequest("GET", "/providers/proxies", timeoutMs = 5000) }
                .getOrNull()?.takeIf { it.first == 200 }?.second.orEmpty()
            val rp = runCatching { smartControllerRequest("GET", "/providers/rules", timeoutMs = 5000) }
                .getOrNull()?.takeIf { it.first == 200 }?.second.orEmpty()
            if (pp.isNotEmpty() || rp.isNotEmpty()) {
                return mapOf("source" to "clash-rest", "proxyProviders" to pp, "ruleProviders" to rp)
            }
        }
        return emptyMap()
    }

    fun updateProvider(name: String, type: String): String {
        if (!healthy()) return "请先启动代理后再更新远程提供者。"
        if (selected == "concord" && ConcordNativeBackend.isRunning) {
            return ConcordNativeBackend.updateProvider(name)
        }
        if (selected == "mihomo-smart" && current?.ctlPort?.let { it > 0 } == true) {
            val encoded = java.net.URLEncoder.encode(name, "UTF-8").replace("+", "%20")
            val endpoint = if (type.equals("Rule", ignoreCase = true)) {
                "/providers/rules/$encoded"
            } else {
                "/providers/proxies/$encoded"
            }
            val (code, body) = smartControllerRequest("PUT", endpoint, timeoutMs = 30000)
            return if (code == 200 || code == 204) "" else "HTTP $code: $body"
        }
        return "当前内核暂不支持直接更新远程提供者。"
    }

    fun getMode(): String {
        if (!healthy()) return ""
        if (selected == "concord" && ConcordNativeBackend.isRunning) {
            return ConcordNativeBackend.getMode()
        }
        if (selected == "mihomo-smart" && current?.ctlPort?.let { it > 0 } == true) {
            val (code, body) = smartControllerRequest("GET", "/configs", timeoutMs = 4000)
            if (code == 200 && body.isNotEmpty()) {
                return runCatching { JSONObject(body).optString("mode", "").trim().lowercase() }.getOrDefault("")
            }
        }
        return ""
    }

    fun patchMode(mode: String): Boolean {
        if (!healthy()) return false
        val normalized = mode.trim().lowercase()
        if (normalized !in listOf("rule", "global", "direct")) return false
        if (selected == "concord" && ConcordNativeBackend.isRunning) {
            return ConcordNativeBackend.patchMode(normalized)
        }
        if (selected == "mihomo-smart" && current?.ctlPort?.let { it > 0 } == true) {
            val body = JSONObject().put("mode", normalized).toString()
            val (code, _) = smartControllerRequest("PATCH", "/configs", body = body, timeoutMs = 4000)
            return code == 200 || code == 204
        }
        return false
    }

    @Synchronized fun stop() {
        if (external || child != null || ConcordNativeBackend.isRunning) check(Core.setBackend(-1,""))
        if (ConcordNativeBackend.isRunning || current?.kind == "concord") {
            ConcordNativeBackend.stop()
        }
        child?.let(::terminate)
        child = null
        current = null
    }

    @Synchronized fun start() {
        recoveryFailed = false
        if (!external) { check(Core.setBackend(0,"")); return }
        if (healthy()) return
        check(Core.setBackend(-1,""))
        val selectedFile = File(dir, "selected.json")
        check(selectedFile.isFile && selectedFile.length() > 0) { "Missing prepared backend config" }
        val plan = prepare(selected, selectedFile.readText())
        try { launch(plan) } catch (e: Exception) { stop(); throw e }
    }

    // Only the VPN owner may call this. Rollback uses the original working plan.
    @Synchronized fun select(kind: String, source: String, running: Boolean, rebind: () -> Unit) {
        check(running == (com.appshub.bettbox.GlobalState.currentRunState == com.appshub.bettbox.RunState.START))
        if (kind != DEFAULT && !running && source.isEmpty()) {
            // Allow pre-selecting a verified core while VPN is stopped and no profile is chosen yet.
            if (kind == "concord") {
                check(ConcordNativeBackend.isAvailable()) { "Android APK 未内置 libconcord.so" }
            } else {
                executable(kind)
            }
            check(Core.setBackend(-1, ""))
            stop()
            File(dir, "selected.json").delete()
            selected = kind
            check(prefs.edit().putString("kind", kind).commit())
            recoveryFailed = false
            return
        }
        val next = if (kind == DEFAULT) null else {
            check(source.isNotEmpty()) { "Config required" }
            prepare(kind, source)
        }
        val old = selected
        val previous = current
        val changedOwner = (old == DEFAULT) != (kind == DEFAULT)
        val file = File(dir, "selected.json")
        val saved = if (file.exists()) file.readText() else null
        try {
            if (running) { check(Core.setBackend(-1,"")); stop() }
            selected = kind
            if (running && (changedOwner || recoveryFailed)) rebind()
            if (running && next != null) launch(next)
            if (!running && next != null) check(Core.setBackend(-1,""))
            if (next == null) check(Core.setBackend(0,""))
            File(dir, "next.tmp").also { it.writeText(source); check(it.renameTo(file)) }
            check(prefs.edit().putString("kind",kind).commit())
            recoveryFailed = false
        } catch (e: Exception) {
            selected = old
            try {
                if (running) check(Core.setBackend(-1,""))
                stop()
                if (saved != null) file.writeText(saved)
                check(prefs.edit().putString("kind",old).commit())
                if (running && (changedOwner || recoveryFailed)) rebind()
                if (running && old != DEFAULT) launch(requireNotNull(previous))
                if (old == DEFAULT) check(Core.setBackend(0,""))
                recoveryFailed = false
            } catch (failure: Exception) {
                recoveryFailed = true
                try {
                    Core.setBackend(-1,"")
                    stop()
                } finally {
                    ServicePlugin.notifyBackendBlocked()
                }
                throw failure
            }
            throw e
        }
    }
}
