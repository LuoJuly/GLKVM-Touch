package io.github.luojuly.glkvmtouch;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.util.Arrays;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** Opt-in password storage scoped to the canonical HTTPS origin (including port). */
final class DeviceVault implements Edid.Backup {
    private static final String ALIAS = "glkvmtouch.local.admin.v1";
    private final SharedPreferences preferences;
    private final String origin;
    private final String slot;

    DeviceVault(Context context, String key) {
        this(context,key,"admin:");
    }
    static DeviceVault keyboard(Context context,String key){
        return new DeviceVault(context,"keyboard-shelf:"+key,"private:");
    }
    private DeviceVault(Context context,String key,String prefix){
        slot=prefix+key;
        preferences = context.getSharedPreferences("native-devices", Context.MODE_PRIVATE);
        origin = key;
    }

    private static synchronized SecretKey key(boolean create) throws GeneralSecurityException, IOException {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        SecretKey existing = (SecretKey) store.getKey(ALIAS, null);
        if (existing != null) return existing;
        if (!create) throw new GeneralSecurityException();
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
        return generator.generateKey();
    }

    boolean hasPassword() { return preferences.contains(slot); }
    void forget() { preferences.edit().remove(slot).apply(); }

    void remember(String password) throws GeneralSecurityException, IOException {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key(true));
        cipher.updateAAD(origin.getBytes(StandardCharsets.UTF_8));
        byte[] raw = password.getBytes(StandardCharsets.UTF_8);
        try {
            byte[] nonce = cipher.getIV();
            if (nonce.length != 12) throw new GeneralSecurityException();
            byte[] encrypted = cipher.doFinal(raw);
            byte[] value = Arrays.copyOf(nonce, nonce.length + encrypted.length);
            System.arraycopy(encrypted, 0, value, nonce.length, encrypted.length);
            if (!preferences.edit().putString(slot, Base64.getEncoder().encodeToString(value)).commit())
                throw new IOException();
        } finally { Arrays.fill(raw, (byte) 0); }
    }

    String password() throws GeneralSecurityException, IOException {
        byte[] value = Base64.getDecoder().decode(preferences.getString(slot, ""));
        if (value.length <= 28) throw new GeneralSecurityException();
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key(false), new GCMParameterSpec(128, value, 0, 12));
        cipher.updateAAD(origin.getBytes(StandardCharsets.UTF_8));
        byte[] raw = cipher.doFinal(value, 12, value.length-12);
        try { return new String(raw, StandardCharsets.UTF_8); }
        finally { Arrays.fill(raw, (byte) 0); }
    }

    @Override public String previous() { return Edid.normalize(preferences.getString("edid:" + origin, null)); }
    @Override public boolean save(String value) {
        if (value == null || !value.equals(Edid.normalize(value))) return false;
        return preferences.edit().putString("edid:" + origin, value).commit();
    }
}
