using ControlPlus.Domain.Catalog;
using Xunit;

namespace ControlPlus.Domain.Tests;

public sealed class ProductPricePolicyTests
{
    [Theory]
    [InlineData(-1, false)]
    [InlineData(0, false)]
    [InlineData(1, false)]
    [InlineData(99, false)]
    [InlineData(100, true)]
    [InlineData(101, true)]
    public void CatalogPrice_HasInclusiveMinimumOfOneHundred(int price, bool valid) =>
        Assert.Equal(valid, ProductPricePolicy.IsValid(price));

    [Fact]
    public void PendingOrderProduct_OnlyAllowsZeroAsMissingPriceAndKeepsWholePesos()
    {
        Assert.True(ProductPricePolicy.IsValidRetailPrice(0m, allowWithoutPrice: true));
        Assert.False(ProductPricePolicy.IsValidRetailPrice(99m, allowWithoutPrice: true));
        Assert.False(ProductPricePolicy.IsValid(100.5m));
        Assert.True(ProductPricePolicy.IsValidRetailPrice(100m, allowWithoutPrice: true));
    }
}
