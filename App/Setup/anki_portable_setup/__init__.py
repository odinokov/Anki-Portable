"""Anki-Portable setup: default settings, recommended add-ons, no built-in updater."""

import functools
import traceback
from pathlib import Path

from aqt import mw

# Other aqt names are imported where they are used: if a later Anki drops one,
# only that feature is lost and the updater replacement still happens.

TITLE = "Anki Portable"
MARKER = "anki_portable_init"  # collection config, synced with the collection
SETTINGS_ASKED = "anki_portable_settings_asked"  # profile prefs, this computer only
ADDONS_ASKED = "anki_portable_addons_asked"  # global prefs, this computer only
PROGRESS_BAR = 1708250053
ADDON_IDS = (
    874215009,  # Advanced Browser
    2494384865,  # Button Colours (Good, Again)
    877182321,  # Enhance main window
    759844606,  # FSRS Helper
    1771074083,  # Review Heatmap
    671965183,  # Flag label
    PROGRESS_BAR,
    1021636467,  # AJT Card Management
)


def safely(function):
    """A later Anki may drop an API used here; Anki must still start."""

    @functools.wraps(function)
    def wrapper(*args):
        try:
            function(*args)
        except Exception:
            traceback.print_exc()

    return wrapper


@safely
def enable_fsrs(col) -> None:
    """Turn FSRS on as the deck options screen does, so reviewed cards get a memory state."""
    from anki.decks import UpdateDeckConfigs

    state = col.decks.get_deck_configs_for_update(1)  # 1 = the "Default" deck
    if state.fsrs:
        return
    deck = state.current_deck
    preset = next(c.config for c in state.all_config if c.config.id == deck.config_id)
    limits = deck.limits
    # A lapsed "today only" limit would apply again if it were sent back.
    if not limits.review_today_active:
        limits.ClearField("review_today")
    if not limits.new_today_active:
        limits.ClearField("new_today")
    col.decks.update_deck_configs(
        UpdateDeckConfigs(
            target_deck_id=1,
            configs=[preset],  # the last one is assigned to the target deck
            limits=limits,
            card_state_customizer=state.card_state_customizer,
            new_cards_ignore_review_limit=state.new_cards_ignore_review_limit,
            apply_all_parent_limits=state.apply_all_parent_limits,
            fsrs=True,
            fsrs_health_check=state.fsrs_health_check,
            fsrs_reschedule=False,
        )
    )


def apply_settings(col) -> None:
    col.set_config("collapseTime", 0)  # learn ahead limit, seconds
    col.set_config("timeLim", 25 * 60)  # timebox
    preset = col.decks.get_config(1)  # "Default"
    preset["new"].update(perDay=9999, delays=[1, 10], order=0, bury=True)  # 0 = random
    preset["rev"].update(perDay=9999, bury=True)
    preset["buryInterdayLearning"] = True
    col.decks.update_config(preset)
    labels = col.get_config("flagLabels", {})
    labels.update({"1": "Hard problem", "3": "Controversial", "4": "Maybe check later?"})
    col.set_config("flagLabels", labels)
    enable_fsrs(col)  # for the whole collection
    col.set_config(MARKER, 1)  # last, so an interrupted run is repeated


@safely
def offer_settings() -> None:
    col = mw.col
    if col.get_config(MARKER, None):
        return
    if not col.is_empty():
        if mw.pm.profile.get(SETTINGS_ASKED):
            return
        from aqt.utils import askUser

        yes = askUser(
            "Apply the Anki-Portable settings to this collection?\n\n"
            "This changes the Default deck preset (9999 new cards and reviews a day, "
            "learning steps 1m 10m, random insertion order, bury new, review and "
            "interday learning siblings), the learn ahead limit, "
            "the timebox and the names of flags 1, 3 and 4.\n\n"
            "It also turns on FSRS, which changes how all cards in the collection "
            "are scheduled, in every deck and preset. Due dates are not moved now.\n\n"
            "If you sync, the changes also reach your other devices.",
            parent=mw,
            defaultno=True,
            title=TITLE,
        )
        mw.pm.profile[SETTINGS_ASKED] = True
        if not yes:
            return
    apply_settings(col)
    mw.flags.require_refresh()
    mw.reset()


def missing_addons() -> list[int]:
    installed = set(mw.addonManager.allAddons())
    return [i for i in ADDON_IDS if str(i) not in installed]


@safely
def configure_progress_bar(log) -> None:
    """Show number and percent. Only for a copy we have just installed."""
    from aqt.addons import InstallOk

    if not any(i == PROGRESS_BAR and isinstance(r, InstallOk) for i, r in log):
        return
    manager, module = mw.addonManager, str(PROGRESS_BAR)
    if "config" in manager.addonMeta(module):
        return
    config = manager.getConfig(module) or {}
    keys = [k for k in ("showNumber", "showPercent") if k in config]
    if keys:
        # Before the restart: on its first load the add-on saves its own config.
        manager.writeConfig(module, config | dict.fromkeys(keys, True))


@safely
def install_addons(*_) -> None:
    ids = missing_addons()
    if not ids:
        from aqt.utils import showInfo

        showInfo("All recommended add-ons are installed.", parent=mw, title=TITLE)
        return
    from aqt.addons import download_addons, show_log_to_user

    def on_done(log) -> None:
        configure_progress_bar(log)
        show_log_to_user(mw, log, title=TITLE)

    # Anki's own downloader; its result window says that a restart is needed.
    download_addons(mw, mw.addonManager, ids, on_done)


@safely
def offer_addons() -> None:
    if mw.pm.meta.get(ADDONS_ASKED) or not missing_addons():
        return
    from aqt.utils import askUser

    yes = askUser(
        f"Install the {len(missing_addons())} recommended add-ons from AnkiWeb now? "
        "This needs internet.\n\nYou can also do it later from the Tools menu.",
        parent=mw,
        title=TITLE,
    )
    mw.pm.meta[ADDONS_ASKED] = True
    if yes:
        install_addons()


def show_update_help(*_) -> None:
    from aqt.utils import showInfo

    root = Path(mw.pm.base).parent.parent  # <root>/Data/Anki2
    showInfo(
        f"Close Anki, then double-click Install-Update.bat in:\n{root}",
        parent=mw,
        title=TITLE,
    )


@safely
def disable_update_check() -> None:
    mw.pm.set_update_check(False)


@safely
def redirect_update_check() -> None:
    action = mw.form.action_check_for_updates
    action.triggered.disconnect()  # Anki's handler would install Anki with msiexec
    action.triggered.connect(show_update_help)


@safely
def add_menu_item() -> None:
    from aqt.qt import QAction

    action = QAction(f"{TITLE}: install recommended add-ons", mw)
    action.triggered.connect(install_addons)
    mw.form.menuTools.addAction(action)


@safely
def add_hooks() -> None:
    from aqt import gui_hooks

    gui_hooks.profile_did_open.append(offer_settings)
    gui_hooks.profile_did_open.append(offer_addons)
    # A first sync replaces the collection, and the settings with it.
    gui_hooks.sync_did_finish.append(offer_settings)


def setup() -> None:
    disable_update_check()
    redirect_update_check()
    add_menu_item()
    add_hooks()


if mw is not None:
    setup()
