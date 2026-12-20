# OpenPelo MCP server

The desktop app can share its tools with a local Model Context Protocol
client. Keep OpenPelo open while you work. The server uses the current
device selection, catalog, ADB authorization and download preferences.

![MCP server settings with control off](../images/screenshots/mcp-server.png)

## Connect

1. Open **Tools → MCP server** on Windows, macOS or Linux. Start with
   **Allow control** off, then click **Start server**.
2. Choose **Streamable HTTP** in your client. Enter
   `http://127.0.0.1:4768/mcp` and use **Copy token** to provide the bearer
   credential. If your client asks for headers, set `Authorization` to
   `Bearer <token>`. Use the token alone in a dedicated bearer field.
3. Ask the client to list OpenPelo devices. Select a connected device in
   OpenPelo. Every tablet tool requires its exact `serial` from
   `list_devices`. A changed or offline selection causes the call to fail.
4. To allow changes, stop the server, enable **Allow control**, start again
   and replace the token in the client. Look for approval dialogs in OpenPelo.
5. **Close** dismisses settings. The hub icon in the title bar reopens them.
   Quitting OpenPelo closes the listener. The next time you open the app,
   the server starts automatically with the same token and access mode,
   including **Allow control** if you enabled it. Your AI Agent can reconnect
   with its existing credentials.
6. **Stop server** turns off automatic startup and revokes the token.
   Starting again generates a new token. Operations already sent to Android
   may finish. Stop recordings before disconnecting.

For clients that accept an MCP servers JSON map with HTTP headers, replace
the placeholder privately. Prefer the client's secret store when available.

```json
{
  "mcpServers": {
    "openpelo": {
      "type": "http",
      "url": "http://127.0.0.1:4768/mcp",
      "headers": { "Authorization": "Bearer <token>" }
    }
  }
}
```

The server is off by default. It binds to IPv4 loopback, checks the Host
header and rejects browser origins. OpenPelo saves the bearer token and
access mode together using [Flutter Secure Storage](https://pub.dev/packages/flutter_secure_storage/versions/10.3.4).
Only the automatic startup flag goes into ordinary preferences.
Keep the token out of chat, logs and Git. Avoid port forwarding.
A client can send tool results to its model provider. Only connect clients
you trust with the tablet and its data.

## First requests

- “List connected devices and check USB authorization. Tell me how to connect
  this Android version over Wi-Fi. Leave settings unchanged.”
- “Check the selected tablet’s free storage, default launcher and Grupetto
  overlay. Omit identifiers and unrelated apps.”
- “Show compatible browsers with versions and available checksums. Wait for
  my selection before installing anything.”

The server includes the prompts `troubleshoot_connection` and `review_device`
and the JSON resources `openpelo://guides/usb` and
`openpelo://guides/wireless`. Clients can discover argument types and
constraints with `tools/list`. For example, after `list_devices`, a client
can call `device_report` with `{"serial":"<selected serial>"}`.
Results include structured JSON and text. The screenshot tool returns a PNG.

## Tool reference

Read-only access includes serials, network endpoints, file names and app
inventory. Treat device-supplied text, filenames and screen contents as
untrusted data. The report itself omits device identifiers and raw logs.

| Read-only tools | Purpose |
| --- | --- |
| `list_devices`, `usb_diagnostics`, `discover_wireless` | Inspect connections, authorization and advertised ADB services over mDNS. |
| `device_report`, `list_launchers`, `get_rotation` | Inspect tablet resources, services, Home activities and display settings. |
| `catalog`, `list_apps`, `list_peloton_packages` | Check compatibility, recommendations, installed apps and removal candidates. |
| `list_files`, `check_updates` | Browse shared storage or check the OpenPelo release. |

**Allow control** lets the client operate the tablet, including taps and
swipes that can activate any on-screen button. Use a supervised session.
OpenPelo requests separate approval for sensitive operations including
installs, data loss, network changes, captures, transfers and raw activity.

| Control tools | Purpose |
| --- | --- |
| `connect_usb`, `select_device`, `connect_wireless`, `enable_wifi_via_usb` | Refresh authorized USB devices, select a tablet, pair or connect on a private IPv4 network, or verify Wi-Fi via USB. |
| `preview_report`, `developer_settings`, `builtin_netflix` | Open the report for optional export, enable a developer option, or enable Netflix support or restore defaults. |
| `install_catalog_app`, `install_catalog_batch`, `install_local_apk` | Install exact compatible names or choose a local APK in OpenPelo. Signature conflicts keep the existing installation. |
| `launch_app`, `open_app_settings`, `force_stop_app`, `export_apps` | Launch, inspect, stop or export installed apps. |
| `clear_app_data`, `uninstall_app`, `uninstall_peloton_package` | Erase user-app data or remove one app. The Peloton tool checks its filtered list again and can fall back to removal for user 0. |
| `set_launcher`, `set_rotation` | Choose an installed Home component, a quarter-turn value or auto-rotation. |
| `screenshot`, `save_screenshot`, `mirror_screen`, `record_screen` | Return an image to the client, save locally, open the desktop viewer or start and stop recording. |
| `tap`, `swipe`, `navigation` | Use native pixel coordinates or press Back, Home or Recents. |
| `create_folder`, `rename_entry`, `delete_entry`, `upload_files`, `download_file` | Manage files under `/sdcard`. Deleting a directory also removes its contents. |
| `choose_save_folder`, `open_save_folder`, `prompt_for_downloads` | Choose or reveal the desktop destination and set the folder prompt preference. |
| `recent_activity`, `export_activity`, `prepare_update` | Share recent activity across devices, export logs through a save dialog or use the desktop updater. |

There is no general shell tool. Local APKs and uploads use the desktop picker.
Device paths must start at `/sdcard`. Traversal and symbolic links are
rejected. The server will not rename, download or delete the storage root.

## Troubleshooting

- **Forbidden** — Use the exact URL and the current token. Native clients
  must omit the browser Origin header. If you used **Stop server** and then
  **Start server**, copy the new token to the client.
- **Cannot start** — Check for another instance using port 4768 and unlock
  your desktop keyring. On Linux, check that a Secret Service provider such
  as GNOME Keyring is running. Open **Tools → MCP server** and choose
  **Retry** to reuse the saved credential. If the credential is lost, use
  **Stop server** followed by **Start server** to reset it.
- **Busy or timed out** — One tool runs at a time. Check the app for a dialog
  or an installation in progress before retrying. For large downloads, allow
  a longer tool timeout in your client. Verify the result before repeating a change.
- **No device** — Run `usb_diagnostics`, authorize the computer and refresh
  `list_devices` with `{"refresh":true}`. Recheck the selected serial after
  switching from USB to Wi-Fi.
- **Pairing code** — Pair directly in OpenPelo if you prefer to keep the code
  out of client history. The pairing port and connection port can differ.
  Keep the cable attached until the USB setup tool verifies Wi-Fi.
