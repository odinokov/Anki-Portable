"""Run: QT_QPA_PLATFORM=offscreen pytest tests (needs anki==26.11 and aqt==26.11)."""

import importlib.util
import json
import os
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.dont_write_bytecode = True

import aqt
import aqt.addons
import aqt.qt
import aqt.utils
from anki.collection import Collection
from aqt.qt import QAction, QApplication, QMenu

SOURCE = Path(__file__).parent.parent / "App/Setup/anki_portable_setup/__init__.py"
app = QApplication.instance() or QApplication([])


class Asked(list):
    answer = True

    def __call__(self, text, **kwargs):
        self.append((text, kwargs))
        return self.answer


def load():
    spec = importlib.util.spec_from_file_location("anki_portable_setup", SOURCE)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.fixture
def addon(tmp_path, monkeypatch):
    module = load()

    col = Collection(str(tmp_path / "collection.anki2"))
    installed: list[str] = []
    module.mw = SimpleNamespace(
        col=col,
        pm=SimpleNamespace(profile={}, meta={}, base=str(tmp_path / "Data" / "Anki2")),
        flags=SimpleNamespace(require_refresh=lambda: None),
        reset=lambda: None,
        addonManager=SimpleNamespace(allAddons=lambda: installed),
    )
    module.installed = installed
    module.asked = Asked()
    module.downloads = []
    monkeypatch.setattr(aqt.utils, "askUser", module.asked)
    monkeypatch.setattr(
        aqt.addons,
        "download_addons",
        lambda parent, mgr, ids, on_done, **kw: module.downloads.append(list(ids)),
    )
    yield module
    col.close()


def add_card(col):
    note = col.new_note(col.models.by_name("Basic"))
    note["Front"] = "q"
    col.add_note(note, 1)


def assert_applied(col):
    assert col.get_config("collapseTime") == 0
    assert col.get_config("timeLim") == 1500
    conf = col.decks.get_config(1)
    assert conf["new"]["perDay"] == 9999
    assert conf["rev"]["perDay"] == 9999
    assert conf["new"]["delays"] == [1, 10]
    assert conf["new"]["order"] == 0
    assert conf["new"]["bury"] and conf["rev"]["bury"] and conf["buryInterdayLearning"]
    assert col.get_config("fsrs") is True
    assert col.get_config("flagLabels") == {
        "1": "Hard problem",
        "3": "Controversial",
        "4": "Maybe check later?",
    }


def test_empty_collection_is_configured_without_asking(addon):
    addon.offer_settings()
    assert_applied(addon.mw.col)
    assert not addon.asked


def test_only_the_default_preset_changes(addon):
    col = addon.mw.col
    other = col.decks.add_config_returning_id("Other")
    before = col.decks.get_config(other)
    addon.offer_settings()
    assert col.decks.get_config(other)["new"] == before["new"]
    assert col.decks.get_config(other)["rev"] == before["rev"]


def test_marker_stops_a_second_run(addon):
    addon.offer_settings()
    addon.mw.col.set_config("timeLim", 60)
    addon.offer_settings()
    assert addon.mw.col.get_config("timeLim") == 60


def test_cards_ask_default_no_and_no_is_remembered(addon):
    col = addon.mw.col
    add_card(col)
    addon.asked.answer = False
    addon.offer_settings()
    addon.offer_settings()
    assert len(addon.asked) == 1
    text, kwargs = addon.asked[0]
    assert kwargs["defaultno"] is True
    assert "Default" in text and "sync" in text
    assert "FSRS" in text and "all cards" in text
    assert "bury" in text and "siblings" in text
    assert not col.decks.get_config(1)["new"]["bury"]
    assert col.get_config("timeLim") == 0
    assert not col.get_config("fsrs", False)


def test_cards_and_yes_applies(addon):
    add_card(addon.mw.col)
    addon.offer_settings()
    assert_applied(addon.mw.col)


def add_reviewed_card(col):
    add_card(col)
    card = col.sched.getCard()
    card.start_timer()
    col.sched.answerCard(card, 4)  # Easy: a review card with one revlog entry
    card.load()
    assert card.type == 2 and card.memory_state is None
    return card


def test_yes_computes_memory_state_without_rescheduling(addon):
    col = addon.mw.col
    card = add_reviewed_card(col)
    due, interval = card.due, card.ivl
    addon.offer_settings()
    card.load()
    assert_applied(col)
    assert card.memory_state.stability > 0
    assert (card.due, card.ivl) == (due, interval)


def test_fsrs_already_on_keeps_parameters_and_retention(addon):
    col = addon.mw.col
    conf = col.decks.get_config(1)
    conf["desiredRetention"] = 0.83
    conf["fsrsParams6"] = [0.3 if i == 0 else v for i, v in enumerate(default_params(col))]
    col.decks.update_config(conf)
    col.set_config("fsrs", True)
    before = col.decks.get_config(1)
    addon.offer_settings()
    after = col.decks.get_config(1)
    assert after["desiredRetention"] == before["desiredRetention"]
    assert after["fsrsParams6"] == before["fsrsParams6"]
    assert col.get_config("fsrs") is True


def default_params(col):
    return list(col.decks.get_deck_configs_for_update(1).defaults.config.fsrs_params_6) or [
        0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666,
        0.796, 1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658,
        0.1542,
    ]


def test_turning_fsrs_on_changes_nothing_else_in_presets_or_decks(addon):
    col = addon.mw.col
    own = col.decks.add_config_returning_id("Own")
    other = col.decks.add_config_returning_id("Other")
    deck = col.decks.get(1)
    deck["conf"] = own  # the Default deck uses another preset
    deck["newLimit"] = 7
    deck["reviewLimitToday"] = {"limit": 3, "today": 0}
    deck["desiredRetention"] = 85
    col.decks.save(deck)
    keep = lambda d: {k: v for k, v in d.items() if k not in ("mod", "usn")}
    presets = [keep(col.decks.get_config(i)) for i in (own, other)]
    deck = keep(col.decks.get(1))
    addon.offer_settings()
    assert col.get_config("fsrs") is True
    assert [keep(col.decks.get_config(i)) for i in (own, other)] == presets
    after = keep(col.decks.get(1))
    for key in ("conf", "newLimit", "reviewLimit", "desiredRetention"):
        assert after.get(key) == deck.get(key), key
    today = col.sched.today
    limit = after.get("reviewLimitToday")
    assert not limit or limit["today"] != today or today == 0


def test_missing_fsrs_api_keeps_the_other_settings(addon, monkeypatch):
    col = addon.mw.col
    monkeypatch.delattr(type(col.decks), "update_deck_configs")
    addon.offer_settings()
    assert not col.get_config("fsrs", False)
    assert col.get_config("timeLim") == 1500
    assert col.get_config("flagLabels")["1"] == "Hard problem"
    assert col.get_config(addon.MARKER) == 1


def test_offers_the_eight_addons_once(addon):
    addon.installed.append("874215009")
    addon.offer_addons()
    assert len(addon.ADDON_IDS) == 8 and not {1374772155, 2089200096} & set(addon.ADDON_IDS)
    assert addon.downloads == [[i for i in addon.ADDON_IDS if i != 874215009]]
    addon.offer_addons()
    assert len(addon.asked) == 1


def test_no_to_addons_is_not_asked_again_but_menu_works(addon):
    addon.asked.answer = False
    addon.offer_addons()
    addon.offer_addons()
    assert len(addon.asked) == 1 and not addon.downloads
    addon.install_addons()
    assert addon.downloads == [list(addon.ADDON_IDS)]


def test_update_menu_no_longer_runs_ankis_updater(addon, monkeypatch):
    calls, shown = [], []
    action = QAction("Check for updates", None)
    action.triggered.connect(lambda: calls.append("anki"))
    addon.mw.form = SimpleNamespace(action_check_for_updates=action)
    monkeypatch.setattr(aqt.utils, "showInfo", lambda text, **kw: shown.append(text))
    addon.redirect_update_check()
    action.trigger()
    assert not calls
    assert "Install-Update.bat" in shown[0]
    assert str(Path(addon.mw.pm.base).parent.parent) in shown[0]


def test_setup_adds_the_menu_item_and_hooks(addon, monkeypatch):
    checks, shown, menu = [], [], QMenu()
    hooks = SimpleNamespace(profile_did_open=[], sync_did_finish=[])
    monkeypatch.setattr(aqt, "gui_hooks", hooks)
    monkeypatch.setattr(aqt.utils, "showInfo", lambda text, **kw: shown.append(text))
    monkeypatch.setattr(aqt.qt, "QAction", lambda title, parent: QAction(title, menu))
    addon.mw.pm.set_update_check = checks.append
    addon.mw.form = SimpleNamespace(
        action_check_for_updates=QAction("Check", None), menuTools=menu
    )
    addon.mw.form.action_check_for_updates.triggered.connect(lambda: None)
    addon.setup()
    assert checks == [False]
    assert hooks.profile_did_open == [addon.offer_settings, addon.offer_addons]
    assert hooks.sync_did_finish == [addon.offer_settings]
    addon.installed.extend(str(i) for i in addon.ADDON_IDS)
    [item] = menu.actions()
    item.trigger()
    assert not addon.downloads and "All recommended" in shown[0]
    addon.offer_addons()
    assert not addon.asked


def test_setup_survives_a_missing_anki_api(addon):
    addon.mw = SimpleNamespace()  # no pm, form or menu at all
    addon.setup()


@pytest.mark.parametrize(
    "module, name",
    [
        (aqt, "gui_hooks"),
        (aqt.addons, "download_addons"),
        (aqt.addons, "show_log_to_user"),
        (aqt.utils, "askUser"),
        (aqt.utils, "showInfo"),
        (aqt.qt, "QAction"),
        (aqt.qt, "qconnect"),
    ],
)
def test_one_missing_import_still_replaces_the_updater(monkeypatch, module, name):
    monkeypatch.delattr(module, name)
    monkeypatch.setitem(sys.modules, f"{module.__name__}.{name}", None)
    addon = load()
    calls = []
    action = QAction("Check for updates", None)
    action.triggered.connect(lambda: calls.append("anki"))
    addon.mw = SimpleNamespace(
        pm=SimpleNamespace(set_update_check=lambda on: None, base="x/Data/Anki2"),
        form=SimpleNamespace(action_check_for_updates=action),
    )
    addon.redirect_update_check()
    assert action.receivers(action.triggered) == 1
    if name != "showInfo":
        monkeypatch.setattr(aqt.utils, "showInfo", lambda text, **kw: None)
        action.trigger()
    assert not calls


BAR = "1708250053"


def make_addon(manager, config, meta=None):
    folder = Path(manager.addonsFolder(BAR))
    folder.mkdir(parents=True)
    (folder / "__init__.py").write_text("")
    (folder / "config.json").write_text(json.dumps(config))
    if meta is not None:
        (folder / "meta.json").write_text(json.dumps(meta))


def run_install(addon, monkeypatch, tmp_path, downloaded, *, config=None, meta=None, ok=True):
    """Install through Anki's real AddonManager config code; only the download is faked."""
    manager = aqt.addons.AddonManager.__new__(aqt.addons.AddonManager)
    manager.addonsFolder = lambda module="": str(tmp_path / "addons21" / module)
    manager.allAddons = lambda: [
        p.name for p in (tmp_path / "addons21").glob("*") if (p / "__init__.py").exists()
    ]
    addon.mw.addonManager = manager
    (tmp_path / "addons21").mkdir()
    if config is not None and not downloaded:
        make_addon(manager, config, meta)
    shown = []

    def download(parent, mgr, ids, on_done, **kw):
        log = []
        if downloaded and int(BAR) in ids:
            result = aqt.addons.DownloadError(status_code=404)
            if ok:
                make_addon(manager, config, meta)
                result = aqt.addons.InstallOk(name="Progress Bar", conflicts=set(), compatible=True)
            log = [(int(BAR), result)]
        on_done(log)

    monkeypatch.setattr(aqt.addons, "download_addons", download)
    monkeypatch.setattr(aqt.addons, "show_log_to_user", lambda *a, **kw: shown.append(a))
    addon.install_addons()
    assert shown
    path = Path(manager.addonsFolder(BAR)) / "meta.json"
    return json.loads(path.read_text()) if path.exists() else None


DEFAULTS = {"showNumber": False, "showPercent": False, "color": "blue"}


def test_new_progress_bar_shows_number_and_percent(addon, monkeypatch, tmp_path):
    meta = run_install(addon, monkeypatch, tmp_path, True, config=DEFAULTS, meta={"name": "x"})
    assert meta == {"name": "x", "config": {"showNumber": True, "showPercent": True, "color": "blue"}}


def test_existing_user_config_is_untouched(addon, monkeypatch, tmp_path):
    user = {"config": {"showNumber": False}}
    assert run_install(addon, monkeypatch, tmp_path, True, config=DEFAULTS, meta=user) == user


def test_already_installed_progress_bar_is_untouched(addon, monkeypatch, tmp_path):
    assert run_install(addon, monkeypatch, tmp_path, False, config=DEFAULTS) is None


def test_renamed_key_is_ignored(addon, monkeypatch, tmp_path):
    config = {"showNumbers": False, "showPercent": False}
    meta = run_install(addon, monkeypatch, tmp_path, True, config=config)
    assert meta == {"config": {"showNumbers": False, "showPercent": True}}


def test_both_keys_renamed_writes_nothing(addon, monkeypatch, tmp_path):
    assert run_install(addon, monkeypatch, tmp_path, True, config={"other": 1}) is None


def test_failed_download_writes_nothing(addon, monkeypatch, tmp_path):
    assert run_install(addon, monkeypatch, tmp_path, True, config=DEFAULTS, ok=False) is None
    assert not (tmp_path / "addons21" / BAR).exists()
