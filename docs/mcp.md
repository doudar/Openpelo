# OpenPelo MCP server

The desktop app can share its tools with a local Model Context Protocol
client. Keep OpenPelo open while you work. The server uses the current
device selection, catalog, ADB authorization and download preferences.

![MCP server settings with control off](../images/screenshots/mcp-server.png)

## Connect

1. Open **Tools → MCP server** on Windows, macOS or Linux. Leave
   **Allow control** off for read-only access, then click **Start server**.
2. In your AI Agent, choose **Streamable HTTP**, use **Copy URL** to enter
   `http://127.0.0.1:4768/mcp` and leave authentication off.
3. Ask the client to list OpenPelo devices. Select a connected device in
   OpenPelo. Every tablet tool requires its exact `serial` from
   `list_devices`. A changed or offline selection causes the call to fail.
4. To allow changes, stop the server, enable **Allow control** and start
   the server again. Watch for approval dialogs in OpenPelo.
5. **Close** dismisses settings. The hub icon in the title bar reopens them.
   Quitting OpenPelo closes the listener. The next time you open the app,
   the server starts automatically with the same access mode.
6. **Stop server** disconnects clients and turns off automatic startup.
   Operations already sent to Android may finish. Stop recordings before
   disconnecting.

**Upgrading from the token-based version?** Start the server once to opt in
to local access. Remove the old bearer token or Authorization header from
your client. OpenPelo no longer reads the stored credential.

Clients that accept an MCP servers JSON map can use this configuration.

```json
{
  "mcpServers": {
    "openpelo": {
      "type": "http",
      "url": "http://127.0.0.1:4768/mcp"
    }
  }
}
```

## Who can connect

The server is off by default. It listens on IPv4 loopback, verifies the
peer address and Host header and rejects requests with an Origin header.
**Any local process that can reach the port can use the enabled tools**,
including apps run by other users on a shared computer. Keep MCP off on
shared or untrusted machines. Avoid proxies, tunnels and port forwarding.
A client can send tool results to its model provider.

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
| `peloton_changes` | Compare built-in Peloton packages and Home with the saved snapshot. Saves one on this computer if none exists. |
| `catalog`, `list_apps`, `list_peloton_packages` | Check compatibility, recommendations, installed apps and removal candidates. |
| `list_files`, `check_updates` | Browse shared storage or check the OpenPelo release. |

With **Allow control** on, any local client can request screenshots of the
selected tablet or open the live viewer without a prompt. Clients can also
tap and swipe to activate on-screen buttons. Supervise the session.
OpenPelo still asks before saving screenshots to disk, recording video,
installing apps, deleting data, changing network settings, transferring
files or sharing raw activity.

| Control tools | Purpose |
| --- | --- |
| `connect_usb`, `select_device`, `connect_wireless`, `enable_wifi_via_usb` | Refresh authorized USB devices, select a tablet, pair or connect on a private IPv4 network, or verify Wi-Fi via USB. |
| `preview_report`, `developer_settings`, `builtin_netflix` | Open the report for optional export, enable a developer option, or enable Netflix support or restore defaults. |
| `install_catalog_app`, `install_catalog_batch`, `install_local_apk` | Install exact compatible names or choose a local APK in OpenPelo. Signature conflicts keep the existing installation. After a successful Netflix install, OpenPelo applies the Netflix fixes if the Peloton plugin is present. This disables the plugin and can hide other overlays. |
| `launch_app`, `open_app_settings`, `force_stop_app`, `export_apps` | Launch, inspect, stop or export installed apps. |
| `clear_app_data`, `uninstall_app`, `uninstall_peloton_package` | Erase user-app data or remove one app. The Peloton tool checks its filtered list again and can fall back to removal for user 0. |
| `restore_peloton` | Restore items listed by `peloton_changes`, then read the tablet again to confirm. The snapshot can't be replaced through MCP. |
| `set_launcher`, `set_rotation` | Choose an installed Home component, a quarter-turn value or auto-rotation. |
| `screenshot`, `mirror_screen` | Return a PNG to the client or open the live desktop viewer without further approval. |
| `save_screenshot`, `record_screen` | Ask before saving a screenshot locally or starting or stopping a recording. |
| `tap`, `swipe`, `navigation` | Use native pixel coordinates or press Back, Home or Recents. |
| `create_folder`, `rename_entry`, `delete_entry`, `upload_files`, `download_file` | Manage files under `/sdcard`. Deleting a directory also removes its contents. |
| `choose_save_folder`, `open_save_folder`, `prompt_for_downloads` | Choose or reveal the desktop destination and set the folder prompt preference. |
| `recent_activity`, `export_activity`, `prepare_update` | Share recent activity across devices, export logs through a save dialog or use the desktop updater. |

There is no general shell tool. Local APKs and uploads use the desktop picker.
Device paths must start at `/sdcard`. Traversal and symbolic links are
rejected. The server will not rename, download or delete the storage root.

## Troubleshooting

- **Forbidden** — Use a native client on the same computer with the exact
  URL above. Check that the client sends no Origin header and connects directly.
- **Cannot start** — Check for another instance using port 4768. After
  resolving the conflict, open **Tools → MCP server** and choose **Retry**
  or **Start server**.
- **Busy or timed out** — One tool runs at a time. Check the app for a dialog
  or an installation in progress before retrying. For large downloads, allow
  a longer tool timeout in your client. Verify the result before repeating a change.
- **No device** — Run `usb_diagnostics`, authorize the computer and refresh
  `list_devices` with `{"refresh":true}`. Recheck the selected serial after
  switching from USB to Wi-Fi.
- **Pairing code** — Pair directly in OpenPelo if you prefer to keep the code
  out of client history. The pairing port and connection port can differ.
  Keep the cable attached until the USB setup tool verifies Wi-Fi.
