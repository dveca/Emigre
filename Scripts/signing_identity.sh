# Picks the code signing identity. Sourced by install.sh and the other scripts
# that sign, so they all sign the same way.
#	1. EMIGRE_SIGN_IDENTITY, if set.
#	2. A local certificate named "Emigre Local Dev", if the keychain has one.
#	3. Ad-hoc (-), with a tip.
# Sets and exports: EMIGRE_SIGN_IDENTITY.
if [ -z "${EMIGRE_SIGN_IDENTITY:-}" ]; then
	identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
	case "$identities" in
		*'"Emigre Local Dev"'*) EMIGRE_SIGN_IDENTITY="Emigre Local Dev" ;;
		*)
			EMIGRE_SIGN_IDENTITY="-"
			echo "tip: to keep privacy grants across rebuilds, create a trusted \"Emigre Local Dev\" Code Signing certificate (Keychain Access > Certificate Assistant > Create a Certificate)." >&2
			;;
	esac
	unset identities
fi
export EMIGRE_SIGN_IDENTITY
