module installcoordinator.gui.host;

import app_essentials;
import dlangui;
import installcoordinator.client;
import installcoordinator.gui.updates_ui;
import installcoordinator.paths;
import installcoordinator.shortcuts;
import installcoordinator.types;
import installcoordinator.versioninfo;
import std.conv : to;
import std.file : thisExePath;
import std.json;
import std.string : split;

class CoordinatorFrame : VerticalLayout
{
    StringListWidget queueList;
    StringListWidget historyList;
    EditBox detailEdit;
    CheckBox lockElevation;
    CheckBox batchTerms;
    ComboBox scopeCombo;
    string[] queueIds;
    string[] historyIds;
    string selectedJobId;
    AppEssentials essentials;

    this()
    {
        super("coordinatorFrame");
        layoutWidth(FILL_PARENT).layoutHeight(FILL_PARENT).padding(8);
        ensureDaemonStarted();
        auto topBar = new HorizontalLayout;
        lockElevation = new CheckBox(null, "Lock admin for session"d);
        batchTerms = new CheckBox(null, "Batch policy acceptance"d);
        scopeCombo = new ComboBox("scopeCombo", ["perUser"d, "perMachine"d]);
        scopeCombo.selectedItemIndex = 0;
        auto installAll = new Button(null, "Install all ready"d);
        auto refresh = new Button(null, "Refresh"d);
        topBar.addChild(lockElevation);
        topBar.addChild(batchTerms);
        topBar.addChild(scopeCombo);
        topBar.addChild(installAll);
        topBar.addChild(refresh);

        queueList = new StringListWidget("queueList");
        queueList.minWidth(280).layoutHeight(FILL_PARENT);
        historyList = new StringListWidget("historyList");
        historyList.minWidth(280).layoutHeight(FILL_PARENT);
        detailEdit = new EditBox("detailEdit");
        detailEdit.readOnly = true;
        detailEdit.layoutWidth(FILL_PARENT).layoutHeight(FILL_PARENT).layoutWeight(1);

        auto lists = new HorizontalLayout;
        lists.layoutWidth(FILL_PARENT).layoutHeight(FILL_PARENT).layoutWeight(1);
        lists.addChild(queueList);
        lists.addChild(historyList);
        lists.addChild(detailEdit);

        auto actions = new HorizontalLayout;
        auto pinDesktop = new Button(null, "Pin to Desktop"d);
        auto pinStart = new Button(null, "Add to Start Menu"d);
        auto updatesBtn = new Button(null, "Settings — Updates & Diagnostics"d);
        actions.addChild(pinDesktop);
        actions.addChild(pinStart);
        actions.addChild(updatesBtn);

        updatesBtn.click = delegate(Widget) {
            if (essentials is null)
                essentials = createInstallCoordinatorEssentials(this.window);
            showUpdatesDiagnosticsDialog(this.window, essentials);
            return true;
        };

        auto title = new TextWidget(null, to!dstring(aboutLine()));
        addChild(title);
        version (Windows)
        {
            if (!isElevated())
                addChild(new TextWidget(null, "Run elevated to lock admin for session."d));
        }
        addChild(topBar);
        addChild(lists);
        addChild(actions);

        installAll.click = delegate(Widget) { onInstallAll(); return true; };
        refresh.click = delegate(Widget) { refreshLists(); return true; };
        lockElevation.click = delegate(Widget) { pushSession(); return true; };
        batchTerms.click = delegate(Widget) { pushSession(); return true; };
        queueList.itemSelected = delegate(Widget, int index) {
            if (index >= 0 && index < cast(int) queueIds.length)
                selectJob(queueIds[index]);
            return true;
        };
        historyList.itemSelected = delegate(Widget, int index) {
            if (index >= 0 && index < cast(int) historyIds.length)
                selectJob(historyIds[index]);
            return true;
        };
        pinDesktop.click = delegate(Widget) { createSelectedShortcut(ShortcutKind.desktop); return true; };
        pinStart.click = delegate(Widget) { createSelectedShortcut(ShortcutKind.startMenu); return true; };

        pushSession();
        refreshLists();
    }

    void refreshLists()
    {
        dstring[] nextQueueLines;
        string[] nextQueueIds;
        dstring[] nextHistoryLines;
        string[] nextHistoryIds;
        try
        {
            JSONValue pf = JSONValue.emptyObject;
            pf["filter"] = JSONValue("active");
            auto active = callDaemon("list", pf);
            if ("jobs" in active)
                foreach (j; active["jobs"].array)
                {
                    nextQueueIds ~= j["id"].str;
                    nextQueueLines ~= to!dstring(formatJobLine(j));
                }
            JSONValue hf = JSONValue.emptyObject;
            hf["filter"] = JSONValue("history");
            auto hist = callDaemon("list", hf);
            if ("jobs" in hist)
                foreach (j; hist["jobs"].array)
                {
                    nextHistoryIds ~= j["id"].str;
                    nextHistoryLines ~= to!dstring(formatJobLine(j));
                }
            queueIds = nextQueueIds;
            queueList.items = nextQueueLines;
            historyIds = nextHistoryIds;
            historyList.items = nextHistoryLines;
        }
        catch (Exception e)
        {
            detailEdit.text = to!dstring("Daemon: " ~ e.msg);
        }
    }

    string formatJobLine(JSONValue j)
    {
        return j["id"].str ~ "\t" ~ j["state"].str ~ "\t" ~ j["displayName"].str;
    }

    void selectJob(string id)
    {
        selectedJobId = id;
        JSONValue p = JSONValue.emptyObject;
        p["id"] = JSONValue(id);
        auto r = callDaemon("get", p);
        detailEdit.text = to!dstring(r.toPrettyString());
    }

    void pushSession()
    {
        JSONValue p = JSONValue.emptyObject;
        p["elevationMode"] = JSONValue(lockElevation.checked ? "lockedForSession" : "promptEach");
        p["defaultScope"] = JSONValue(scopeCombo.selectedItemIndex == 1 ? "perMachine" : "perUser");
        p["batchTermsReady"] = JSONValue(batchTerms.checked);
        p["grantElevation"] = JSONValue(lockElevation.checked);
        callDaemon("session", p);
    }

    void onInstallAll()
    {
        JSONValue pf = JSONValue.emptyObject;
        pf["filter"] = JSONValue("active");
        auto active = callDaemon("list", pf);
        if (!("jobs" in active))
            return;
        foreach (j; active["jobs"].array)
        {
            auto st = j["state"].str;
            if (st == "collecting" || st == "ready")
            {
                JSONValue c = JSONValue.emptyObject;
                c["id"] = j["id"];
                c["termsAccepted"] = JSONValue(true);
                c["scope"] = JSONValue(scopeCombo.selectedItemIndex == 1 ? "perMachine" : "perUser");
                callDaemon("commit", c);
            }
        }
        refreshLists();
    }

    void createSelectedShortcut(ShortcutKind kind)
    {
        if (!selectedJobId.length)
            return;
        JSONValue p = JSONValue.emptyObject;
        p["id"] = JSONValue(selectedJobId);
        auto r = callDaemon("get", p);
        if (!("job" in r))
            return;
        auto job = r["job"];
        auto manifest = ("sourceManifest" in job) ? job["sourceManifest"].str : "";
        if (!manifest.length)
            return;
        import std.stdio : writeln;
        writeln(createShortcut(job["displayName"].str, thisExePath(), manifest, kind));
    }
}
