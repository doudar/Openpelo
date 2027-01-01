package com.doudar.openpelo.streams;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.widget.Toast;

public final class Stream extends Activity {
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        // Resolve the launcher alias. Never forward caller-supplied extras.
        String component = getIntent().getComponent().getClassName();
        String game = component.substring(component.lastIndexOf('.') + 1);
        SharedPreferences prefs = getSharedPreferences("streams", 0);
        String uuid = prefs.getString("UUID", null);
        int id = prefs.getInt(game, 0);
        if (uuid == null || id <= 0) {
            Toast.makeText(this, "Set up cycling streams in OpenPelo again.", Toast.LENGTH_LONG).show();
        } else {
            try {
                startActivity(new Intent(Intent.ACTION_VIEW)
                        .setClassName("com.limelight", "com.limelight.ShortcutTrampoline")
                        .putExtra("UUID", uuid)
                        .putExtra("AppId", Integer.toString(id))
                        .putExtra("AppName", game + " (OpenPelo)"));
            } catch (ActivityNotFoundException | SecurityException e) {
                Toast.makeText(this, "Install or update Moonlight in OpenPelo.", Toast.LENGTH_LONG).show();
            }
        }
        finish();
    }
}
