package com.doudar.openpelo.streams;

import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import java.util.UUID;

public final class Configure extends BroadcastReceiver {
    private static final String[] GAMES = {"ROUVY", "Zwift", "MyWhoosh"};

    @Override public void onReceive(Context context, Intent intent) {
        String uuid = intent.getStringExtra("UUID");
        if (uuid == null) return;
        try {
            UUID.fromString(uuid);
        } catch (IllegalArgumentException e) {
            return;
        }

        SharedPreferences.Editor prefs = context.getSharedPreferences("streams", 0)
                .edit().clear().putString("UUID", uuid);
        int count = 0;
        for (String game : GAMES) {
            if (!intent.hasExtra(game)) continue;
            int id = intent.getIntExtra(game, 0);
            if (id <= 0) return;
            prefs.putInt(game, id);
            count++;
        }
        if (count == 0 || !prefs.commit()) return;

        PackageManager pm = context.getPackageManager();
        String pkg = context.getPackageName();
        for (String game : GAMES) {
            pm.setComponentEnabledSetting(new ComponentName(pkg, pkg + "." + game),
                    intent.hasExtra(game) ? PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                            : PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP);
        }
        setResult(1, "OPENPELO_CONFIGURED", null);
    }
}
