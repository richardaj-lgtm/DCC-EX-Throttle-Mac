// myAutomation.h – EXRAIL set-up: trackside lighting on a second motor shield
//
// TRACKSIDE LIGHTING on the second (top) Arduino motor shield.
// The shield's channel A enable input is wired to Mega pin 22 and channel B to pin 23
// (see the lighting set-up guide). Pin HIGH = that channel's screw terminals are live.
//
// Each lighting circuit is a VIRTUAL_TURNOUT with an id from 9000 to 9999 and a
// description starting "Light:". DCC-EX Throttle shows these on its Lighting tab as
// on/off switches (Thrown = on); Engine Driver and JMRI show them as turnouts.
// Routes with ids 9000-9999 appear on the Lighting tab as scenes.
//
// To add or rename a light: edit below, then double-click
// "Upload FINE ACK firmware.command" in Documents/Arduino/DCCEXThrottle.

// ---------- Start-up: runs once when the command station starts ----------
RESET(22)     // lighting circuit A off
RESET(23)     // lighting circuit B off
// To have a circuit on from start-up, add e.g.  THROW(9001)
DONE

// ---------- Lighting circuits ----------
VIRTUAL_TURNOUT(9001, "Light: Circuit A - station platform")
ONTHROW(9001)  SET(22)    DONE
ONCLOSE(9001)  RESET(22)  DONE

VIRTUAL_TURNOUT(9002, "Light: Circuit B - yard floodlights")
ONTHROW(9002)  SET(23)    DONE
ONCLOSE(9002)  RESET(23)  DONE

// ---------- Lighting scenes (optional) ----------
ROUTE(9101, "Lights: all on")
  THROW(9001)
  THROW(9002)
  DONE

ROUTE(9102, "Lights: all off")
  CLOSE(9001)
  CLOSE(9002)
  DONE
