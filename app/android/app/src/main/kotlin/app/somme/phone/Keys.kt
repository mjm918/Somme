package app.somme.phone

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import java.lang.ref.WeakReference
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.spec.MGF1ParameterSpec
import java.security.spec.X509EncodedKeySpec
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource

/**
 * Somme's secrets on this phone. Each is locked with a key that never leaves
 * the phone's own key store, and only what is locked is written down. The
 * core calls [read], [write] and [delete], never on the main thread.
 */
object Keys {
    private const val STORE = "AndroidKeyStore"
    private const val DEVICE = "somme.device"
    private const val PERSON = "somme.person."

    /** How long the question for a finger or a face may stay. */
    private const val PATIENCE_SECONDS = 120L

    private lateinit var app: Context
    private var front: WeakReference<Activity>? = null

    fun begin(activity: Activity) {
        app = activity.applicationContext
        front = WeakReference(activity)
    }

    private val kept: SharedPreferences get() = app.getSharedPreferences("keys", Context.MODE_PRIVATE)
    private val store: KeyStore get() = KeyStore.getInstance(STORE).apply { load(null) }

    @JvmStatic
    fun read(name: String): String? {
        val written = kept.getString(name, null) ?: return null
        val (kind, first, second) = written.split(':')
        return if (kind == "device") {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, deviceKey(), GCMParameterSpec(128, bytes(first)))
            String(cipher.doFinal(bytes(second)))
        } else {
            val key = store.getKey(PERSON + name, null) as PrivateKey?
            val cipher = Cipher.getInstance(FOR_PERSON)
            try {
                if (key == null) throw KeyPermanentlyInvalidatedException()
                cipher.init(Cipher.DECRYPT_MODE, key, PADDING)
            } catch (_: KeyPermanentlyInvalidatedException) {
                // A finger or a face was added: the master password is asked for.
                delete(name)
                return null
            }
            String(ask("Open Somme", "Use Password", cipher).doFinal(bytes(second)))
        }
    }

    /**
     * [person]: reading it takes a finger or a face each time. Writing does
     * not: it is locked with the open half of a pair.
     */
    @JvmStatic
    fun write(name: String, secret: String, person: Boolean) {
        delete(name)
        val written = if (person) {
            val made = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_RSA, STORE)
            val spec = KeyGenParameterSpec.Builder(PERSON + name, KeyProperties.PURPOSE_DECRYPT)
                .setKeySize(2048)
                .setDigests(KeyProperties.DIGEST_SHA256)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_RSA_OAEP)
                .setUserAuthenticationRequired(true)
                .setInvalidatedByBiometricEnrollment(true)
            if (Build.VERSION.SDK_INT >= 30) spec.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
            made.initialize(spec.build())
            // The key store's own form of it asks for the owner here too.
            val open = KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(made.generateKeyPair().public.encoded))
            val cipher = Cipher.getInstance(FOR_PERSON)
            cipher.init(Cipher.ENCRYPT_MODE, open, PADDING)
            "person::" + text(cipher.doFinal(secret.toByteArray()))
        } else {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, deviceKey())
            val locked = cipher.doFinal(secret.toByteArray())
            "device:" + text(cipher.iv) + ":" + text(locked)
        }
        check(kept.edit().putString(name, written).commit()) { "The phone could not write it down." }
    }

    @JvmStatic
    fun delete(name: String) {
        check(kept.edit().remove(name).commit()) { "The phone could not forget it." }
        store.deleteEntry(PERSON + name)
    }

    private const val FOR_PERSON = "RSA/ECB/OAEPPadding"

    // The key store takes SHA-1 for this part, whatever the digest.
    private val PADDING = OAEPParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA1, PSource.PSpecified.DEFAULT)

    /** For what is needed while nobody looks, as to sync: the phone has to be unlocked. */
    @Synchronized
    private fun deviceKey(): SecretKey {
        (store.getKey(DEVICE, null) as SecretKey?)?.let { return it }
        val made = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE)
        made.init(
            KeyGenParameterSpec.Builder(DEVICE, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                // Before Android 15 this lost keys on phones without a screen lock.
                .setUnlockedDeviceRequired(Build.VERSION.SDK_INT >= 35)
                .build()
        )
        return made.generateKey()
    }

    /** Shows the phone's own question, and waits for the answer. */
    private fun ask(title: String, no: String, cipher: Cipher): Cipher {
        check(Looper.myLooper() != Looper.getMainLooper()) { "The question can't wait on the main thread." }
        val activity = front?.get() ?: error("Somme is not in front.")
        val done = CountDownLatch(1)
        val stop = CancellationSignal()
        var opened: Cipher? = null
        var why = "Nobody answered."
        Handler(Looper.getMainLooper()).post {
            val prompt = BiometricPrompt.Builder(activity)
                .setTitle(title)
                .setNegativeButton(no, activity.mainExecutor) { _, _ ->
                    why = "The master password was picked."
                    done.countDown()
                }
            if (Build.VERSION.SDK_INT >= 30) prompt.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            prompt.build().authenticate(BiometricPrompt.CryptoObject(cipher), stop, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    opened = result.cryptoObject?.cipher
                    done.countDown()
                }

                override fun onAuthenticationError(code: Int, said: CharSequence?) {
                    why = said?.toString() ?: why
                    done.countDown()
                }
            })
        }
        if (!done.await(PATIENCE_SECONDS, TimeUnit.SECONDS)) stop.cancel()
        return opened ?: error(why)
    }

    /** `finger`, `face`, or null when neither is set up. */
    fun biometry(): String? {
        val manager = app.getSystemService(BiometricManager::class.java) ?: return null
        val can = if (Build.VERSION.SDK_INT >= 30) {
            manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        } else {
            @Suppress("DEPRECATION")
            manager.canAuthenticate()
        }
        if (can != BiometricManager.BIOMETRIC_SUCCESS) return null
        return if (app.packageManager.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)) "finger" else "face"
    }

    /**
     * Asks whether the owner holds the phone, by finger, face or the phone's
     * code. A phone without a code can't tell, and says yes: Somme's own
     * password opened the vault there.
     */
    fun confirm(activity: Activity, why: String, then: (Boolean) -> Unit) {
        if (app.getSystemService(KeyguardManager::class.java)?.isDeviceSecure != true) return then(true)
        val prompt = BiometricPrompt.Builder(activity).setTitle(why)
        if (Build.VERSION.SDK_INT >= 30) {
            prompt.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_WEAK or BiometricManager.Authenticators.DEVICE_CREDENTIAL)
        } else {
            @Suppress("DEPRECATION")
            prompt.setDeviceCredentialAllowed(true)
        }
        prompt.build().authenticate(CancellationSignal(), activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) = then(true)
            override fun onAuthenticationError(code: Int, said: CharSequence?) = then(false)
        })
    }

    private fun text(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.NO_WRAP)
    private fun bytes(text: String) = Base64.decode(text, Base64.NO_WRAP)
}
