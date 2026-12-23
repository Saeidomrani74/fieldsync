using FieldSync.Api.Auth;

namespace FieldSync.Api.Tests;

public sealed class AuthHelperTests
{
    [Fact]
    public void PasswordHasher_Verify_AcceptsMatchingPasswordAndRejectsWrongOne()
    {
        var hash = PasswordHasher.Hash("correct-horse-battery-staple");

        Assert.True(PasswordHasher.Verify("correct-horse-battery-staple", hash));
        Assert.False(PasswordHasher.Verify("wrong-password", hash));
    }

    [Fact]
    public void PasswordHasher_Hash_UsesUniqueSaltPerCall()
    {
        var hashA = PasswordHasher.Hash("same-password");
        var hashB = PasswordHasher.Hash("same-password");

        Assert.NotEqual(hashA, hashB);
    }

    [Fact]
    public void RefreshTokenHelper_HashToken_IsDeterministic64CharLowerHex()
    {
        var raw = RefreshTokenHelper.GenerateRawToken();
        var hashA = RefreshTokenHelper.HashToken(raw);
        var hashB = RefreshTokenHelper.HashToken(raw);

        Assert.Equal(hashA, hashB);
        Assert.Equal(64, hashA.Length);
        Assert.Equal(hashA.ToLowerInvariant(), hashA);
    }
}
