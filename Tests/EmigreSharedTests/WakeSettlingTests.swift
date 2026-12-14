// Role: Tests for the post-wake guard: stuck key repeats and the settling window.

import Testing
@testable import EmigreShared

private let space: Int64 = 49
private let later = 60 * WakeSettling.afterWake

/// A guard that slept and woke at time 0.
private func woken() -> WakeSettling {
	var guardState = WakeSettling()
	guardState.sleeping(at: 0)
	guardState.woke(at: 0)
	return guardState
}

@Test func repeatsPassWithoutASleep() {
	var state = WakeSettling()
	#expect(state.keyDown(space, isRepeat: true, at: 5) == .pass)
}

@Test func unclosedWakeKeyStaysSuppressedAfterTheWindow() {
	var state = woken()
	#expect(state.keyDown(space, isRepeat: false, at: 1) == .pass)
	#expect(state.keyDown(space, isRepeat: true, at: 2) == .dropAndRelease)
	#expect(!state.isOpen(at: later))
	#expect(state.keyDown(space, isRepeat: true, at: later) == .drop)
}

@Test func wakeKeyNeverSeenGoingDownIsStillSuppressed() {
	var state = woken()
	#expect(state.keyDown(space, isRepeat: true, at: later) == .dropAndRelease)
	#expect(state.keyDown(space, isRepeat: true, at: 2 * later) == .drop)
}

@Test func keyUpClearsTheStuckKey() {
	var state = woken()
	_ = state.keyDown(space, isRepeat: true, at: 1)
	state.keyUp(space, at: later)
	#expect(state.keyDown(space, isRepeat: true, at: later + 1) == .pass)
}

@Test func freshKeyPressAfterTheWindowRestoresRepeats() {
	var state = woken()
	_ = state.keyDown(space, isRepeat: true, at: 1)
	#expect(state.keyDown(0, isRepeat: false, at: later) == .pass)
	#expect(state.keyDown(0, isRepeat: true, at: later + 1) == .pass)
}

@Test func keyPressInsideTheWindowKeepsGuarding() {
	var state = woken()
	_ = state.keyDown(0, isRepeat: false, at: 1)
	#expect(state.keyDown(space, isRepeat: true, at: later) == .dropAndRelease)
}
