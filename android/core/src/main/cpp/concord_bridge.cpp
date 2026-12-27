#include "jni_helper.h"

#include <android/log.h>
#include <cstdint>
#include <cstring>
#include <dlfcn.h>
#include <jni.h>
#include <pthread.h>

extern JavaVM *global_java_vm();

namespace {

constexpr const char *kTag = "ConcordJNI";

struct ConcordPlatformHost {
    void *context;
    bool (*protect)(void *context, int32_t fd);
    int32_t (*resolve_uid)(void *context, int32_t protocol, const char *source, const char *target);
    size_t (*resolve_package)(void *context, int32_t uid, uint8_t *buffer, size_t capacity);
    void (*release)(void *context);
};

using ConcordThreadHook = void (*)(void *context);
using ConcordDeliverFn = bool (*)(void *context, const uint8_t *data, size_t len);
using ConcordReleaseFn = void (*)(void *context);

using ConcordStartFn = int32_t (*)(ConcordThreadHook on_thread_start, void *context);
using ConcordSetHostFn = int32_t (*)(const ConcordPlatformHost *host);
using ConcordOpenCbFn = uint64_t (*)(ConcordDeliverFn deliver, void *context, ConcordReleaseFn release);
using ConcordSendFn = int32_t (*)(uint64_t session, const uint8_t *data, size_t len);
using ConcordCloseFn = void (*)(uint64_t session);
using ConcordAdoptFdFn = uint64_t (*)(int32_t fd);

pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;

struct ScopedMutex {
    pthread_mutex_t *m;
    explicit ScopedMutex(pthread_mutex_t *mu) : m(mu) { pthread_mutex_lock(m); }
    ~ScopedMutex() { pthread_mutex_unlock(m); }
};
void *g_handle = nullptr;
ConcordStartFn g_start = nullptr;
ConcordSetHostFn g_set_host = nullptr;
ConcordOpenCbFn g_open_cb = nullptr;
ConcordSendFn g_send = nullptr;
ConcordCloseFn g_close = nullptr;
ConcordAdoptFdFn g_adopt_fd = nullptr;

jmethodID g_host_protect = nullptr;
jmethodID g_host_resolve_uid = nullptr;
jmethodID g_host_resolve_pkg = nullptr;
jmethodID g_cb_on_message = nullptr;

bool ensure_method_ids(JNIEnv *env) {
    if (g_host_protect && g_host_resolve_uid && g_host_resolve_pkg && g_cb_on_message) {
        return true;
    }
    jclass host_cls = env->FindClass("com/appshub/bettbox/core/ConcordHost");
    if (!host_cls) {
        jni_catch_exception(env);
        return false;
    }
    g_host_protect = env->GetMethodID(host_cls, "protect", "(I)Z");
    g_host_resolve_uid = env->GetMethodID(host_cls, "resolveUid", "(ILjava/lang/String;Ljava/lang/String;)I");
    g_host_resolve_pkg = env->GetMethodID(host_cls, "resolvePackage", "(I)Ljava/lang/String;");
    env->DeleteLocalRef(host_cls);

    jclass cb_cls = env->FindClass("com/appshub/bettbox/core/ConcordSessionCallback");
    if (!cb_cls) {
        jni_catch_exception(env);
        return false;
    }
    g_cb_on_message = env->GetMethodID(cb_cls, "onMessage", "([B)Z");
    env->DeleteLocalRef(cb_cls);

    return g_host_protect && g_host_resolve_uid && g_host_resolve_pkg && g_cb_on_message;
}

void on_concord_thread_start(void *context) {
    auto *vm = reinterpret_cast<JavaVM *>(context);
    if (!vm) return;
    JNIEnv *env = nullptr;
    if (vm->GetEnv(reinterpret_cast<void **>(&env), JNI_VERSION_1_6) != JNI_OK) {
        vm->AttachCurrentThreadAsDaemon(&env, nullptr);
    }
}

bool host_protect_cb(void *context, int32_t fd) {
    if (!context || !g_host_protect) return false;
    ATTACH_JNI();
    jboolean ok = env->CallBooleanMethod(static_cast<jobject>(context), g_host_protect, static_cast<jint>(fd));
    if (jni_catch_exception(env)) return false;
    return ok == JNI_TRUE;
}

int32_t host_resolve_uid_cb(void *context, int32_t protocol, const char *source, const char *target) {
    if (!context || !g_host_resolve_uid) return -1;
    ATTACH_JNI();
    if (env->PushLocalFrame(8) < 0) return -1;
    jstring jsrc = new_string(source ? source : "");
    jstring jdst = new_string(target ? target : "");
    jint uid = env->CallIntMethod(static_cast<jobject>(context), g_host_resolve_uid,
                                  static_cast<jint>(protocol), jsrc, jdst);
    const int had_exc = jni_catch_exception(env);
    env->PopLocalFrame(nullptr);
    return had_exc ? -1 : static_cast<int32_t>(uid);
}

size_t host_resolve_package_cb(void *context, int32_t uid, uint8_t *buffer, size_t capacity) {
    if (!context || !g_host_resolve_pkg || !buffer || capacity == 0) return 0;
    ATTACH_JNI();
    if (env->PushLocalFrame(8) < 0) return 0;
    auto pkg = reinterpret_cast<jstring>(
        env->CallObjectMethod(static_cast<jobject>(context), g_host_resolve_pkg, static_cast<jint>(uid))
    );
    if (jni_catch_exception(env) || !pkg) {
        env->PopLocalFrame(nullptr);
        return 0;
    }
    scoped_string utf = get_string(pkg);
    const size_t len = utf ? strlen(utf) : 0;
    if (len > 0 && len <= capacity) {
        memcpy(buffer, utf, len);
    }
    env->PopLocalFrame(nullptr);
    return len;
}

void release_global_ref_cb(void *context) {
    if (!context) return;
    ATTACH_JNI();
    del_global(static_cast<jobject>(context));
}

bool session_deliver_cb(void *context, const uint8_t *data, size_t len) {
    if (!context || !g_cb_on_message) return false;
    if (len > static_cast<size_t>(INT32_MAX)) return false;
    ATTACH_JNI();
    if (env->PushLocalFrame(4) < 0) return false;
    jbyteArray arr = env->NewByteArray(static_cast<jsize>(len));
    if (!arr) {
        jni_catch_exception(env);
        env->PopLocalFrame(nullptr);
        return false;
    }
    if (len > 0 && data != nullptr) {
        env->SetByteArrayRegion(arr, 0, static_cast<jsize>(len), reinterpret_cast<const jbyte *>(data));
    }
    jboolean keep = env->CallBooleanMethod(static_cast<jobject>(context), g_cb_on_message, arr);
    const int had_exc = jni_catch_exception(env);
    env->PopLocalFrame(nullptr);
    return !had_exc && keep == JNI_TRUE;
}

}  // namespace

extern "C" JNIEXPORT jboolean JNICALL
Java_com_appshub_bettbox_core_Core_concordLoad(JNIEnv *env, jobject, jstring pathStr) {
    if (!pathStr) return JNI_FALSE;
    ScopedMutex lock(&g_mu);
    if (!ensure_method_ids(env)) return JNI_FALSE;
    if (g_handle != nullptr) return JNI_TRUE;

    const char *path = env->GetStringUTFChars(pathStr, nullptr);
    if (!path) return JNI_FALSE;
    void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    const char *err = h ? nullptr : dlerror();
    env->ReleaseStringUTFChars(pathStr, path);
    if (!h) {
        __android_log_print(ANDROID_LOG_ERROR, kTag, "dlopen libconcord.so failed: %s", err ? err : "unknown");
        return JNI_FALSE;
    }

    auto fn_start = reinterpret_cast<ConcordStartFn>(dlsym(h, "concord_start"));
    auto fn_host = reinterpret_cast<ConcordSetHostFn>(dlsym(h, "concord_set_platform_host"));
    auto fn_open = reinterpret_cast<ConcordOpenCbFn>(dlsym(h, "concord_open_callback"));
    auto fn_send = reinterpret_cast<ConcordSendFn>(dlsym(h, "concord_send"));
    auto fn_close = reinterpret_cast<ConcordCloseFn>(dlsym(h, "concord_close"));
    auto fn_adopt = reinterpret_cast<ConcordAdoptFdFn>(dlsym(h, "concord_adopt_fd"));

    if (!fn_start || !fn_host || !fn_open || !fn_send || !fn_close) {
        __android_log_print(ANDROID_LOG_ERROR, kTag, "libconcord.so missing required C ABI symbols");
        dlclose(h);
        return JNI_FALSE;
    }

    g_handle = h;
    g_start = fn_start;
    g_set_host = fn_host;
    g_open_cb = fn_open;
    g_send = fn_send;
    g_close = fn_close;
    g_adopt_fd = fn_adopt;
    return JNI_TRUE;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_appshub_bettbox_core_Core_concordStart(JNIEnv *, jobject) {
    ConcordStartFn fn = nullptr;
    {
        ScopedMutex lock(&g_mu);
        fn = g_start;
    }
    if (!fn) return JNI_FALSE;
    return fn(&on_concord_thread_start, global_java_vm()) == 0 ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_appshub_bettbox_core_Core_concordSetHost(JNIEnv *env, jobject, jobject hostObj) {
    ConcordSetHostFn fn = nullptr;
    {
        ScopedMutex lock(&g_mu);
        fn = g_set_host;
    }
    if (!fn) return JNI_FALSE;
    if (hostObj == nullptr) {
        return fn(nullptr) == 0 ? JNI_TRUE : JNI_FALSE;
    }
    jobject global = new_global(hostObj);
    if (!global) return JNI_FALSE;
    ConcordPlatformHost host{
        global,
        &host_protect_cb,
        &host_resolve_uid_cb,
        &host_resolve_package_cb,
        &release_global_ref_cb,
    };
    return fn(&host) == 0 ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jlong JNICALL
Java_com_appshub_bettbox_core_Core_concordOpenSession(JNIEnv *env, jobject, jobject cbObj) {
    ConcordOpenCbFn fn = nullptr;
    {
        ScopedMutex lock(&g_mu);
        fn = g_open_cb;
    }
    if (!fn || !cbObj) return 0;
    jobject global = new_global(cbObj);
    if (!global) return 0;
    const uint64_t sid = fn(&session_deliver_cb, global, &release_global_ref_cb);
    return static_cast<jlong>(sid);
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_appshub_bettbox_core_Core_concordSend(JNIEnv *env, jobject, jlong session, jbyteArray payload) {
    ConcordSendFn fn = nullptr;
    {
        ScopedMutex lock(&g_mu);
        fn = g_send;
    }
    if (!fn || session == 0 || !payload) return JNI_FALSE;
    const jsize len = env->GetArrayLength(payload);
    if (len < 0) return JNI_FALSE;
    jbyte *bytes = env->GetByteArrayElements(payload, nullptr);
    if (!bytes) return JNI_FALSE;
    const int32_t ok = fn(static_cast<uint64_t>(session),
                          reinterpret_cast<const uint8_t *>(bytes),
                          static_cast<size_t>(len));
    env->ReleaseByteArrayElements(payload, bytes, JNI_ABORT);
    return ok != 0 ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT void JNICALL
Java_com_appshub_bettbox_core_Core_concordCloseSession(JNIEnv *, jobject, jlong session) {
    ConcordCloseFn fn = nullptr;
    {
        ScopedMutex lock(&g_mu);
        fn = g_close;
    }
    if (!fn || session == 0) return;
    fn(static_cast<uint64_t>(session));
}
