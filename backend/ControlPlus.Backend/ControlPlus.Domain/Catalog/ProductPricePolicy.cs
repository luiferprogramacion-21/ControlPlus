namespace ControlPlus.Domain.Catalog;

/// <summary>Precios de catálogo en pesos enteros; cero representa únicamente un producto pendiente de precio.</summary>
public static class ProductPricePolicy
{
    public const decimal MinimumPrice = 100m;

    public static bool IsValid(decimal price) =>
        price >= MinimumPrice && price == decimal.Truncate(price);

    public static bool IsValidRetailPrice(decimal price, bool allowWithoutPrice = false) =>
        allowWithoutPrice && price == 0m || IsValid(price);
}
