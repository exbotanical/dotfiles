RootDir="$(dirname "$(readlink -f "$BASH_SOURCE")")"

source "$RootDir/../../.test/shpec_utils.bash"
source "$RootDir/../modules/94-beets/module.bash"

# Answers GET /api/queue with $Queue, or fails as an unreachable app does when $Queue is unset.
curl () {
  [[ -v Queue ]] || return 7
  printf '%s' "$Queue"
}

# Prints the compact queue JSON of jobs in states $@, as the web app answers it.
queue_of () {
  local jobs=() state
  for state in "$@"; do
    jobs+=("{\"id\":\"$state\",\"state\":\"$state\",\"place\":null,\"release\":{\"section\":\"ready\"}}")
  done
  local IFS=,
  printf '{"version":1,"jobs":[%s],"sources":"MusicBrainz"}' "${jobs[*]}"
}

describe '94-beets'
  describe queue_busy
    it 'is busy while any job has not ended, in review included'
      for state in queued hashing checking scanning looking_up preparing ready unidentified failed import_queued importing; do
        Queue=$(queue_of imported "$state" cancelled)
        queue_busy
        assert equal 0 $?
      done
    ti

    it 'is idle when every job has ended or the queue is empty'
      for spec in 'imported skipped error cancelled' ''; do
        read -ra states <<<"$spec"
        Queue=$(queue_of "${states[@]}")
        queue_busy
        assert unequal 0 $?
      done
    ti

    it 'is idle when the web app does not answer'
      unset -v Queue
      queue_busy
      assert unequal 0 $?
    ti
  end_describe
end_describe
