class_name TunnelBuilders
extends RefCounted
## Runs building jobs on worker threads: a few builders, each going straight on to the next
## waiting job instead of idling until the next frame.
##
## The tasks are high priority: Godot only lets low-priority ones use 30% of its worker threads
## (one thread on a 4-core machine, two on 8), whatever the job limit says. The limit given to
## run() is what leaves processor time for the game.
##
## Every call but the jobs themselves is made on the main thread.

var _waiting: Array[Callable] = [] # Jobs no builder has picked up yet, most urgent first (_mutex).
var _busy: int = 0                 # Builders at work (_mutex).
var _allowed: int = 1              # More builders than this: the extra ones stop after their job (_mutex).
var _tasks: Array[int] = []        # WorkerThreadPool ids, kept until each has been waited for.
var _mutex: Mutex = Mutex.new()


## How many more jobs to hand over now: one spare per builder, no more, as the caller's queue
## is sorted again when the camera moves.
func room(limit: int) -> int:
	_mutex.lock()
	var free: int = limit - _waiting.size()
	_mutex.unlock()
	return free


## Hands over a job (run() starts it).
func add(job: Callable) -> void:
	_mutex.lock()
	_waiting.append(job)
	_mutex.unlock()


## Builders at work.
func busy() -> int:
	_mutex.lock()
	var count: int = _busy
	_mutex.unlock()
	return count


## Lets up to `limit` builders work on what is waiting. Call once per frame.
func run(limit: int, title: String) -> void:
	for i: int in range(_tasks.size() - 1, -1, -1):
		if WorkerThreadPool.is_task_completed(_tasks[i]):
			WorkerThreadPool.wait_for_task_completion(_tasks[i])
			_tasks.remove_at(i)
	_mutex.lock()
	_allowed = limit
	var more: int = maxi(mini(limit, _busy + _waiting.size()) - _busy, 0)
	_busy += more
	_mutex.unlock()
	for i: int in more:
		_tasks.append(WorkerThreadPool.add_task(_work, true, title))


## Drops the waiting jobs and waits for the ones being built.
func stop() -> void:
	_mutex.lock()
	_waiting.clear()
	_mutex.unlock()
	for task: int in _tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	_tasks.clear()


## One builder, on a worker thread.
func _work() -> void:
	while true:
		_mutex.lock()
		var go_on: bool = not _waiting.is_empty() and _busy <= _allowed
		var job: Callable = _waiting.pop_front() if go_on else Callable()
		if not go_on:
			_busy -= 1
		_mutex.unlock()
		if not go_on:
			return
		job.call()
