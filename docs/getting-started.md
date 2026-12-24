# Getting started

This guide takes you from a fresh install to running an incident. Examples use Tallowmere University, the fictional campus from the mock servers.

## Install

1. Download `AV-Disaster-Response-v<version>-windows-x64.zip` from the Releases page.
2. Check it against `SHA256SUMS.txt` from the same release:

   ```powershell
   Get-FileHash .\AV-Disaster-Response-v<version>-windows-x64.zip -Algorithm SHA256
   ```

3. Unzip it to a folder you keep, such as `C:\Tools\AV Disaster Response`.
4. Run `av_disaster_response.exe`. Release builds may be unsigned until the project has a code-signing certificate, so Windows SmartScreen may warn. If the checksum matched, choose **More info**, then **Run anyway**. Windows 11 Smart App Control, and campus application control such as AppLocker or WDAC, can block an unsigned app with no **Run anyway** option. If that happens, ask your IT team to allow the app.

Only one copy of the app runs at a time. A second copy refuses to start.

To build from source instead, see [Build from source](../README.md#build-from-source).

## First run: the setup wizard

The wizard opens on the first run. It has seven steps. You can skip a step and come back later from **Settings > Data sources > Open setup wizard**.

### 1. Welcome

Choose **Set up my campus**. **Try demo mode** opens the fictional campus instead (see [Demo mode](#demo-mode)).

### 2. Campus

1. Type the campus name.
2. Pan and zoom the map until it shows the whole campus, then choose **Use this view as the campus area**. You can also type the corner coordinates.
3. Set the default shop location: where technicians start from. Type the coordinates, click the map, or use the centre of the campus area. Once buildings are added, you can also pick the building the shop is in. You can leave it blank and set it later.

### 3. Buildings

1. Choose **Import buildings from OpenStreetMap**. The app sends the campus area's corner coordinates to the public Overpass service and reads building names, outlines and short codes. Nothing else is sent.
2. Untick buildings you don't support, then add the rest.
3. Add any missing building by hand. Choose **Draw outline on the map** and click each corner, or type the corners in the corner list. An outline needs at least 3 corners and must not cross itself.
4. Give each building a short code, such as `SCI`, and the other names your sources use for it, such as `Science` or `SCIENCE HALL`. If you already keep a list of them, you can [import it from a CSV file](#import-building-acronyms-and-aliases-optional) after setup instead of typing each one.

### 4. Data sources

Add each system you use. For each one:

1. Enter the server address (`https://` only) and the account details.
2. Open **Certificate settings** if the server uses a campus certificate authority or a self-signed certificate.
3. Choose **Test connection**. The result reads **Connected**, **Connected, partial data**, **Could not reach**, **Sign-in rejected** or **Misconfigured**.
4. Choose **Save source**.

Passwords, tokens and keys go to the app's secure storage file, encrypted with Windows DPAPI for your Windows account, never into the configuration. Leave a saved password blank when you edit a source to keep it.

The GVE test signs in once and never retries on its own. After a rejected sign-in, the test stays off until you change the user name or password, so a wrong password cannot lock the account.

To use a schedule file, choose the CSV or ICS file, then **Read columns** for a CSV and check the column mapping. The preview warns about columns that may hold names; those columns are never imported.

See [data-sources.md](data-sources.md) for every source's settings and the account it needs.

### 5. Rooms

Choose **Fetch now**. The app reads your sources once and lists the rooms they name that aren't on record yet. Select the rooms to add, then choose **Add** (the button counts the selected rooms). Rooms the app could not match go to the review queue on the **Rooms & devices** screen.

### 6. Network baseline (optional)

A network baseline is a saved list of the devices that answer ping on your AV subnets. A ping source can then watch devices no other source knows.

Get sign-off from your network and security teams first. A subnet sweep can look like an attack to an intrusion detection system.

Choose **Open the Network screen** to set this up now, or skip it. On the Network screen:

- **Requests per second** and **Pings at once** set how gently the sweep runs. They are saved on this PC.
- MAC addresses of hosts on this PC's own subnet come from ARP. For hosts on other subnets they come from NetDisco, when a NetDisco source is set up and turned on. The hosts-found table marks MAC addresses that came from NetDisco. Without NetDisco, those MAC addresses are unknown.
- When you compare a new sweep with a saved baseline, **Ignore** hides a difference you expect. It is saved for that baseline and lasts across sweeps until you choose **Stop ignoring** or **Stop ignoring all**.

See [Ping and subnet scan](data-sources.md#ping-and-subnet-scan).

### 7. Finish

1. Turn on **Start with Windows** if this PC should start monitoring at sign-in.
2. Leave **Keep running in the tray when closed** on, so closing the window keeps monitoring.
3. Choose **Start monitoring**.

## Import building acronyms and aliases (optional)

If you already keep a list of building codes and other names, import it instead of typing each one. In **Settings > Room matching**, choose **Import aliases from CSV** and pick the file. It performs the following:

1. Matches each row to a building you already set up, by its ID, acronym or name. Case, spaces and punctuation do not matter.
2. Shows a preview: what will be added to which building, rows that match no building, and rows it skipped.
3. Saves only when you choose **Apply**. No buildings are created; add missing ones in setup first, then import again.

Example file:

```csv
Building,Acronym,Aliases
Science Hall,SCI,Science; SCNC
Alder Library,LIB,Library | Alder
```

See [Building alias CSV](data-sources.md#building-alias-csv) for every column name and rule.

## Daily monitoring

The app polls each source on its own timer and keeps going in the tray when the window is closed.

- **Tray menu:** Open, Pause monitoring (or Resume monitoring), Declare incident and Quit. Click the icon to open the window.
- **Notifications:** a Windows notification appears when a source stops answering, rejects its sign-in or recovers, and when detection suggests an incident. Notifications carry source names and counts only, never schedule details or people's names.
- **Status screen:** device totals, the network baseline line, source health, buildings ranked by impact, and any suggested incident. The network baseline line says how many baseline hosts are not answering ping, or that no baseline is saved or ping monitoring is off. **Open Network page** takes you to the Network screen. If the ping source is failing, the line reads **Unknown**, never Offline.
- **Map screen:** buildings coloured and labelled by impact. The building list beside it carries the same information as text.
- **Rooms & devices screen:** every room and device, and the review queue for devices the app could not place or de-duplicate with confidence.
- **Pause updates** in the status bar freezes what the screens show while polling carries on. **Pause monitoring** in the tray stops polling.

When a source fails, its devices read **Unknown**, never Offline. The Status screen says which source is failing and since when.

## Running an incident

It performs the following, from detection to close:

1. **Notice.** When detection sees a pattern, such as many devices going offline at once, the Status screen shows **Possible incident** with what was seen. Choose **Review and declare incident**, or **Dismiss for now**. You can also declare by hand with **Declare incident** on the Status screen or in the tray. Detection counts only devices it has seen go offline: devices already offline when monitoring started, or offline ever since the app first saw them, never count as newly offline and are left out of the building rules. If you open the app during an outage that has already begun, declare the incident by hand.
2. **Set the kind.** On the **Incident** screen, pick the kind of incident (power, network, firmware, data source, other or not sure). It only labels the incident.
3. **Add technicians.** Set **Technicians on duty**. Each one gets a label (Tech 1, Tech 2 and so on, which you can rename), an **Available** switch and a **Starts from** place: the shop or a building.
4. **Plan.** Choose **Plan**. The **Plan board** lists each technician's stops in order, highest priority first, with arrival times. Expand **Why this order** on any stop to see the reasons.
5. **Send the run sheets.** In **Run sheets**, choose **Copy run sheet** for one technician or **Copy all run sheets**, then paste into Teams or email, or read them over the radio.
6. **Track the work.** As technicians report in, mark each room **In progress**, **Done** or **Blocked** (with a note), or **Reassign** it.
7. **Replan.** When the plan falls behind, the board shows **Plan is out of date - Replan**. Choose **Replan**. Each technician starts from the building they last reported from, and rooms in progress stay where they are.
8. **Send updates.** In **Messages**, pick a template (Campus status update, Faculty notice or Leadership update), check the preview and choose **Copy message**. You can edit a template or save a custom one.
9. **Keep notes.** Add timeline notes as things happen. The timeline also records each state change and room update.
10. **Recover and close.** When devices come back, choose **Mark recovering**. The incident screen shows how many affected devices are back online and suggests closing once things stay quiet. Choose **Close incident** to finish.

The plan is a suggestion. You can reassign any room, change technician availability and replan at any time.

## History and after-action reports

The **History** screen lists past incidents, newest first, with duration, kind and room counts. Open one to see its summary, room outcomes, last plan and timeline.

To export, open an incident and choose **Export after-action report**. Pick a format, then choose **Save as file**:

- **Full report as Markdown (.md):** summary, room outcomes and timeline in one document.
- **Room outcomes as CSV (.csv):** one row per room, for a spreadsheet.
- **Timeline as CSV (.csv):** one row per timeline entry.

**Include technician labels** is off by default. Technicians are then written as Technician 1, Technician 2 and so on, because the labels you typed may be people's names.

To remove one closed incident and its plans, open it and choose **Delete incident**. The app asks first. An open incident cannot be deleted; close it first.

Closed incidents are kept for 730 days by default. Change this in **Settings > Data and privacy > Keep data for**.

## Settings worth checking

- **Incident detection:** how many devices or buildings count as an incident, and how many polls a pattern must last.
- **Polling:** how often each source is read, normally and during an incident, and **Pause monitoring**.
- **Schedule priority:** the P1 to P5 rules and planner weights.
- **Travel and dispatch:** walking speed, minutes per room, service time per device type and measured walking times between buildings.
- **Room matching:** naming patterns with a pattern tester, building aliases, **Import aliases from CSV** and subnets by building.
- **Data and privacy:** retention, export and import of the configuration (secrets are left out), and **Delete all local data**.

## Demo mode

Demo mode shows the fictional Tallowmere University campus from the mock servers in this repository. Apart from map tiles, and the OpenStreetMap building import and IEEE vendor list if you start them, it reads only from your own PC. It keeps the campus, sources and incidents in memory and saves none of them. It refuses subnet sweeps and ping sources. It has no tray icon, so closing the window ends it.

1. From a copy of this repository, start the mock servers and leave them running:

   ```powershell
   cd tools/mock_servers
   dart run mock_servers
   ```

   The mock servers lay out the fictional class schedule around the current time, so some rooms are in session.

2. Start the app in demo mode, from `app/` in a second terminal:

   ```powershell
   flutter run -d windows --dart-entrypoint-args=--demo
   ```

   Or run a built app with `av_disaster_response.exe --demo`.

3. Stage an outage through the mock servers' control API:

   ```powershell
   Invoke-RestMethod -Method Post -Uri http://127.0.0.1:8700/_control/scenario -ContentType application/json -Body '{"name": "building-power"}'
   ```

   Science Hall loses power two minutes later. Detection suggests an incident after a few polls.

If the mock servers listen on another port, start the app with `--demo-url=http://127.0.0.1:<port>`. Demo mode accepts loopback addresses only. Release builds don't contain the mock servers, so demo mode always needs a copy of the repository.

The scenarios and fake credentials are listed in [tools/mock_servers/README.md](../tools/mock_servers/README.md).
