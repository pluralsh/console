package gitremote

import "testing"

func TestSameRepository(t *testing.T) {
	const pinned = "https://Git.Example:8443/Org/Repo.git"
	for _, u := range []string{"git.example:8443/Org/Repo", "https://git.example:8443/Org/Repo.git/"} {
		if !SameRepository(pinned, u) {
			t.Errorf("same checkout rejected: %s", u)
		}
	}
	for _, u := range []string{"https://git.example/Org/Repo", "https://git.example:9443/Org/Repo", "https://git.example:8443/org/repo", "http://git.example:8443/Org/Repo", ""} {
		if SameRepository(pinned, u) {
			t.Errorf("different checkout accepted: %s", u)
		}
	}
	for _, u := range []string{"git@git.example:Org/Repo.git", "ssh://git@git.example:7999/Org/Repo", "https://git.example:443/Org/Repo"} {
		if !SameRepository("https://git.example/Org/Repo", u) {
			t.Errorf("default HTTPS transport rejected: %s", u)
		}
	}
}
