//* @protected

enyo.requiresWindow(function() {
	// Touch events are not used by enyo on device, due to the need to process
	// mouse events for over, out, move, click processing.
	// Users should use touch events directly via addEventListener.
	//
	// If we're not on a Palm device, then convert touch events to mouse events
	if (!window.PalmSystem) {
		// Lunacy (patch 0019): a touch listener set with document.ontouchstart is passive in
		// current engines (Chrome 56, iOS Safari 15.4), so preventDefault() no longer stops the
		// browser's own mousedown, mouseup and click after a tap. Enyo then sees every tap twice:
		// once from touchend below and again from the browser, which opens and at once closes a
		// popup, and flips a ToggleButton on and straight back off. Drop a trusted mouse event
		// that comes within 500 ms of the end of a synthesized tap, before anything is dispatched.
		// A mouse never sets _lastSyntheticTime, so mouse clicks are untouched, and plain DOM
		// listeners still get the browser's click. dblclick is let through: nothing here
		// synthesizes one, so the browser's is the only one Enyo gets (SizeableImage zooms on it).
		var duplicateTypes = {mousedown: 1, mouseup: 1, click: 1};
		enyo.dispatcher.features.unshift(
			function(e) {
				var t = enyo.iphoneGesture._lastSyntheticTime;
				return Boolean(e.isTrusted && duplicateTypes[e.type] && t !== undefined &&
					(enyo.iphoneGesture._now() - t < 500));
			}
		);
		// add iPhone OS-specific gesture feature
		enyo.dispatcher.features.push(
			function(e) {
				//console.log("iphoneGesture processing ", e.type);
				if (enyo.iphoneGesture[e.type]) {
					enyo.iphoneGesture[e.type](e);
				}
			}
		);
		//
		enyo.iphoneGesture = {
			// A monotonic clock where there is one: a wall clock set back would hold the window
			// open, and drop every mouse click, until it caught up again.
			_now: function() {
				return window.performance && performance.now ? performance.now() : Date.now();
			},
			_send: function(inType, inTouch) {
				//console.log("iphoneGesture._send:", inType);
				//console.log(inTouch.target.tagName);
				var synth = {
					type: inType,
					preventDefault: enyo.nop
				};
				enyo.mixin(synth, inTouch);
				enyo.dispatch(synth);
			},
			touchstart: function(e) {
				this._send("mousedown", e.changedTouches[0]);
				// FIXME: Android 3 will not display keyboard if touch event is prevented
				// note: documentation for android web browser is hard to find.
				if (e.target && e.target.nodeName != "INPUT") {
					e.preventDefault();
				}
			},
			touchmove: function(e) {
				this._send("mousemove", e.changedTouches[0]);
			},
			touchend: function(e) {
				// Stamp once the synthesized mouseup and click have been handled: the browser's own
				// come after them, so a handler that takes a while (rendering a Popup) must not
				// use up the window. finally, so a handler that throws still closes the tap.
				try {
					this._send("mouseup", e.changedTouches[0]);
					this._send("click", e.changedTouches[0]); 
				} finally {
					this._lastSyntheticTime = this._now();
				}
			},
			connect: function() {
				document.ontouchstart = enyo.dispatch; 
				document.ontouchmove = enyo.dispatch; 
				document.ontouchend = enyo.dispatch;
			}
		};
		//
		enyo.iphoneGesture.connect();
	}
});