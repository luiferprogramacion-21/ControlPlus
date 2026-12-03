using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using ControlPlus.Application.Catalog.Contracts;
using ControlPlus.Application.Catalog.Ports;
using ControlPlus.Application.Common;
using ControlPlus.Application.Security.Contracts;
using ControlPlus.Application.Security.Ports;
using ControlPlus.Application.Security.Services;
using ControlPlus.Domain.Catalog;
using ControlPlus.Domain.OfficialModel;
using ControlPlus.Domain.Purchases;
using ControlPlus.Domain.Security.Enums;

namespace ControlPlus.Application.Catalog.Services;

public sealed class CatalogService(
    ICatalogRepository repository,
    IPermissionChecker permissionChecker,
    IUserRepository userRepository,
    IAuditRepository auditRepository,
    IUnitOfWork unitOfWork,
    IClock clock,
    IPasswordHasher passwordHasher,
    IAuthorizerCredentialResolver credentialResolver,
    ILoginAttemptCoordinator loginAttemptCoordinator) : ICatalogService
{
    private static readonly HashSet<string> BarcodeFormats = new(
        ["CODE128", "EAN13", "EAN8", "UPC_A", "OTRO"], StringComparer.OrdinalIgnoreCase);

    public async Task<Result<PagedResult<CategoryDto>>> ListCategoriesAsync(
        ActorContext actor, CategoryListQuery query, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CategoriesRead, cancellationToken);
        if (error is not null) return Result.Failure<PagedResult<CategoryDto>>(error);
        var paging = ValidatePaging(query.Page, query.PageSize);
        if (paging is not null) return Result.Failure<PagedResult<CategoryDto>>(paging);
        var result = await repository.ListCategoriesAsync(query, cancellationToken);
        return Result.Success(new PagedResult<CategoryDto>(result.Items.Select(Map).ToArray(), result.Page, result.PageSize, result.TotalCount));
    }

    public async Task<Result<CategoryDto>> GetCategoryAsync(
        ActorContext actor, Guid categoryId, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CategoriesRead, cancellationToken);
        if (error is not null) return Result.Failure<CategoryDto>(error);
        var category = await repository.GetCategoryAsync(categoryId, cancellationToken);
        return category is null
            ? Result.Failure<CategoryDto>(ApplicationError.NotFound("la categoría"))
            : Result.Success(Map(category));
    }

    public async Task<Result<CategoryDto>> CreateCategoryAsync(
        ActorContext actor, CreateCategoryRequest request, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CategoriesManage, cancellationToken);
        if (error is not null) return Result.Failure<CategoryDto>(error);
        var validation = ValidateCategory(request.Name, request.Description);
        if (validation is not null) return Result.Failure<CategoryDto>(validation);
        if (InvalidAbbreviation(request.Abbreviation))
            return Result.Failure<CategoryDto>(ApplicationError.Validation("La abreviatura debe tener de 2 a 10 letras ASCII."));
        var name = request.Name.Trim();
        if (await repository.CategoryNameExistsAsync(name, null, cancellationToken))
            return Result.Failure<CategoryDto>(ApplicationError.Conflict("Ya existe una categoría con ese nombre."));

        var category = Categoria.Create(name, request.Description, actor.UserId, clock.UtcNow);
        if (string.IsNullOrWhiteSpace(request.Abbreviation))
            return Result.Failure<CategoryDto>(ApplicationError.Validation("La abreviatura es obligatoria."));
        var abbreviation = Categoria.NormalizeAbbreviation(request.Abbreviation);
        if (await repository.CategoryAbbreviationExistsAsync(abbreviation, null, cancellationToken))
            return Result.Failure<CategoryDto>(ApplicationError.Conflict("La abreviatura ya está asignada."));
        category.SetAbbreviation(abbreviation);
        await repository.AddCategoryAsync(category, cancellationToken);
        await AuditWriter.WriteAsync(auditRepository, clock, actor.UserId, AuditAction.CategoryCreated,
            nameof(Categoria), category.Id, new { category.Nombre }, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        return Result.Success(Map(category));
    }

    public async Task<Result<CategoryDto>> UpdateCategoryAsync(
        ActorContext actor, Guid categoryId, UpdateCategoryRequest request, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CategoriesManage, cancellationToken);
        if (error is not null) return Result.Failure<CategoryDto>(error);
        var validation = ValidateCategory(request.Name, request.Description);
        if (validation is not null) return Result.Failure<CategoryDto>(validation);
        if (request.Abbreviation is not null && InvalidAbbreviation(request.Abbreviation))
            return Result.Failure<CategoryDto>(ApplicationError.Validation("La abreviatura debe tener de 2 a 10 letras ASCII."));
        var category = await repository.GetCategoryAsync(categoryId, cancellationToken);
        if (category is null) return Result.Failure<CategoryDto>(ApplicationError.NotFound("la categoría"));
        if (category.Version != request.Version) return Result.Failure<CategoryDto>(VersionConflict);
        var name = request.Name.Trim();
        if (await repository.CategoryNameExistsAsync(name, category.Id, cancellationToken))
            return Result.Failure<CategoryDto>(ApplicationError.Conflict("Ya existe una categoría con ese nombre."));

        if (!string.IsNullOrWhiteSpace(request.Abbreviation))
        {
            var abbreviation = Categoria.NormalizeAbbreviation(request.Abbreviation);
            if (await repository.CategoryAbbreviationExistsAsync(abbreviation, category.Id, cancellationToken))
                return Result.Failure<CategoryDto>(ApplicationError.Conflict("La abreviatura ya está asignada."));
            category.SetAbbreviation(abbreviation);
        }

        category.Update(name, request.Description, actor.UserId, clock.UtcNow);
        await AuditWriter.WriteAsync(auditRepository, clock, actor.UserId, AuditAction.CategoryUpdated,
            nameof(Categoria), category.Id, new { category.Nombre, category.Version }, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        return Result.Success(Map(category));
    }

    public async Task<Result<CategoryDto>> SetCategoryActiveAsync(
        ActorContext actor, Guid categoryId, bool active, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.CategoriesManage, cancellationToken);
        if (error is not null) return Result.Failure<CategoryDto>(error);
        var category = await repository.GetCategoryAsync(categoryId, cancellationToken);
        if (category is null) return Result.Failure<CategoryDto>(ApplicationError.NotFound("la categoría"));
        if (!active && await repository.CategoryHasActiveProductsAsync(category.Id, cancellationToken))
            return Result.Failure<CategoryDto>(ApplicationError.Conflict("No se puede inactivar una categoría con productos activos."));

        if (active) category.Activate(actor.UserId, clock.UtcNow);
        else category.Deactivate(actor.UserId, clock.UtcNow);
        await AuditWriter.WriteAsync(auditRepository, clock, actor.UserId,
            active ? AuditAction.CategoryActivated : AuditAction.CategoryDeactivated,
            nameof(Categoria), category.Id, new { category.Nombre }, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        return Result.Success(Map(category));
    }

    public async Task<Result<IReadOnlyCollection<MeasurementUnitDto>>> ListMeasurementUnitsAsync(
        ActorContext actor, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.ProductsRead, cancellationToken);
        if (error is not null) return Result.Failure<IReadOnlyCollection<MeasurementUnitDto>>(error);
        var units = await repository.ListMeasurementUnitsAsync(cancellationToken);
        return Result.Success<IReadOnlyCollection<MeasurementUnitDto>>(units.Select(Map).ToArray());
    }

    public async Task<Result<PagedResult<ProductDto>>> ListProductsAsync(
        ActorContext actor, ProductListQuery query, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.ProductsRead, cancellationToken);
        if (error is not null) return Result.Failure<PagedResult<ProductDto>>(error);
        var paging = ValidatePaging(query.Page, query.PageSize);
        if (paging is not null) return Result.Failure<PagedResult<ProductDto>>(paging);
        var stockStatus = string.IsNullOrWhiteSpace(query.StockStatus) ? null : query.StockStatus.Trim().ToUpperInvariant();
        if (stockStatus is not null && stockStatus is not (Inventory.Contracts.InventoryStockStatus.Available
                or Inventory.Contracts.InventoryStockStatus.LowStock or Inventory.Contracts.InventoryStockStatus.OutOfStock))
            return Result.Failure<PagedResult<ProductDto>>(ApplicationError.Validation(
                "El estado de existencias debe ser DISPONIBLE, STOCK_BAJO o AGOTADO."));
        query = query with { StockStatus = stockStatus, IncludeInactive = query.IncludeInactive || query.OnlyInactive };

        if (query.IncludeOutOfStock && stockStatus is null &&
            !await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.InventoryRead, cancellationToken))
        {
            return Result.Failure<PagedResult<ProductDto>>(ApplicationError.Forbidden(
                "El listado completo de productos agotados requiere INVENTORY.READ."));
        }

        if (query.IncludeInactive &&
            !await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.ProductsSensitiveUpdate, cancellationToken))
        {
            return Result.Failure<PagedResult<ProductDto>>(ApplicationError.Forbidden(
                "El listado de productos inactivos requiere PRODUCTS.SENSITIVE_UPDATE."));
        }

        var canViewCost = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.ProductCostsRead, cancellationToken);
        var result = await repository.ListProductsAsync(query, cancellationToken);
        return Result.Success(new PagedResult<ProductDto>(result.Items.Select(x => Map(x, canViewCost)).ToArray(), result.Page, result.PageSize, result.TotalCount));
    }

    /// <summary>
    /// Resumen del Catálogo (maqueta 11, 26/11/2026). Solo cuenta productos activos, con el mismo criterio de stock bajo
    /// y agotados que Inventario y el Dashboard; lo consulta quien ve el catálogo.
    /// </summary>
    public async Task<Result<ProductCatalogSummaryDto>> GetProductSummaryAsync(
        ActorContext actor, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.ProductsRead, cancellationToken);
        if (error is not null) return Result.Failure<ProductCatalogSummaryDto>(error);
        return Result.Success(await repository.GetProductSummaryAsync(cancellationToken));
    }

    public async Task<Result<ProductDto>> GetProductAsync(
        ActorContext actor, Guid productId, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.ProductsRead, cancellationToken);
        if (error is not null) return Result.Failure<ProductDto>(error);
        var product = await repository.GetProductAsync(productId, cancellationToken);
        if (product is null) return Result.Failure<ProductDto>(ApplicationError.NotFound("el producto"));
        var canViewCost = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.ProductCostsRead, cancellationToken);
        return Result.Success(Map(product, canViewCost));
    }

    public async Task<Result<ProductPurchaseCostHistoryDto>> GetProductPurchaseCostHistoryAsync(
        ActorContext actor,
        Guid productId,
        ProductPurchaseCostHistoryQuery query,
        CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.ProductCostsRead, cancellationToken);
        if (error is not null) return Result.Failure<ProductPurchaseCostHistoryDto>(error);
        var paging = ValidatePaging(query.Page, query.PageSize);
        if (paging is not null) return Result.Failure<ProductPurchaseCostHistoryDto>(paging);
        var product = await repository.GetProductAsync(productId, cancellationToken);
        if (product is null) return Result.Failure<ProductPurchaseCostHistoryDto>(ApplicationError.NotFound("el producto"));

        var history = await repository.ListProductPurchaseCostsAsync(
            productId, query.Page, query.PageSize, cancellationToken);
        var lastConfirmedCost = await repository.GetLastConfirmedPurchaseCostAsync(productId, cancellationToken);
        return Result.Success(new ProductPurchaseCostHistoryDto(
            product.Id,
            product.CostoPromedio,
            lastConfirmedCost,
            new PagedResult<PurchaseCostHistoryItemDto>(
                history.Items.Select(Map).ToArray(),
                history.Page,
                history.PageSize,
                history.TotalCount)));
    }

    public async Task<Result<ProductDto>> CreateProductAsync(
        ActorContext actor, CreateProductRequest request, string? idempotencyKey = null,
        CancellationToken cancellationToken = default)
    {
        var key = string.IsNullOrWhiteSpace(idempotencyKey) ? null : idempotencyKey.Trim();
        if (idempotencyKey is not null && (key is null || key.Length > 100))
            return Result.Failure<ProductDto>(ApplicationError.Validation("Idempotency-Key debe tener entre 1 y 100 caracteres."));
        if (request.InitialQuantity < 0)
            return Result.Failure<ProductDto>(ApplicationError.Validation("La existencia inicial no puede ser negativa."));
        if (request.InitialQuantity > 0 && key is null)
            return Result.Failure<ProductDto>(ApplicationError.Validation("Idempotency-Key es obligatorio para existencias iniciales."));
        if (request.InitialQuantity > 0 && request.InitialUnitCost is null)
            return Result.Failure<ProductDto>(ApplicationError.Validation("El costo inicial es obligatorio cuando hay existencias."));
        if (request.InitialQuantity == 0 && request.InitialUnitCost is not null)
            return Result.Failure<ProductDto>(ApplicationError.Validation("El costo inicial requiere existencias positivas."));
        if (request.ForPurchaseOrder && (request.SupplierId is null || request.SupplierId == Guid.Empty ||
                request.InitialQuantity != 0 || request.InitialUnitCost is not null))
            return Result.Failure<ProductDto>(ApplicationError.Validation(
                "El producto nuevo de un pedido requiere proveedor y se crea sin existencias ni costo inicial."));
        if (request.InitialUnitCost is decimal cost &&
            (cost < 0 || cost > PurchaseCostPolicy.MaximumFourPlaceAmount || cost != decimal.Round(cost, 4)))
            return Result.Failure<ProductDto>(ApplicationError.Validation("El costo inicial debe ser no negativo y tener hasta cuatro decimales dentro de numeric(18,4)."));

        await using var transaction = await repository.BeginTransactionAsync(cancellationToken);
        Instalacion? installation = null;
        Terminal? terminal = null;
        string? requestHash = null;
        if (key is not null)
        {
            installation = await repository.GetActiveInstallationForUpdateAsync(cancellationToken);
            if (installation is null) return Result.Failure<ProductDto>(ApplicationError.NotFound("la instalación activa"));
        }
        var error = await RequireAsync(actor, PermissionCodes.ProductsCreate, cancellationToken);
        if (error is not null) return Result.Failure<ProductDto>(error);
        if (request.ForPurchaseOrder)
        {
            error = await RequireAsync(actor, PermissionCodes.PurchaseOrdersManage, cancellationToken);
            if (error is not null) return Result.Failure<ProductDto>(error);
        }
        if (request.InitialQuantity > 0)
        {
            var authorization = await userRepository.GetAuthorizationSnapshotAsync(actor.UserId, cancellationToken);
            if (authorization is null || !authorization.Roles.Any(role =>
                    role.Code is RoleCodes.Administrator or RoleCodes.Supervisor))
                return Result.Failure<ProductDto>(ApplicationError.Forbidden());
        }
        if (key is not null)
        {
            requestHash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(JsonSerializer.Serialize(request))));
            var existing = await repository.GetIdempotencyAsync(installation!.Id, key, cancellationToken);
            if (existing is not null)
            {
                if (existing.UsuarioId != actor.UserId || existing.TipoOperacion != "CREAR_PRODUCTO" ||
                    existing.HashSolicitud != requestHash || existing.Entidad != nameof(Producto) ||
                    existing.EntidadId is null || existing.Resultado is null)
                    return Result.Failure<ProductDto>(ApplicationError.Conflict("La clave de idempotencia ya fue utilizada con otra solicitud."));
                if (await repository.GetProductAsync(existing.EntidadId.Value, cancellationToken) is null)
                    return Result.Failure<ProductDto>(ApplicationError.Conflict("El producto de esta operación fue eliminado"));
                var saved = JsonSerializer.Deserialize<ProductDto>(existing.Resultado)!;
                var canViewCost = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.ProductCostsRead, cancellationToken);
                return Result.Success(saved.RestrictCostVisibility(canViewCost));
            }
            terminal = await repository.GetActiveTerminalAsync(installation.Id, cancellationToken);
            if (terminal is null) return Result.Failure<ProductDto>(ApplicationError.NotFound("la terminal activa"));
        }
        var requestedInternalCode = NormalizeOptional(request.InternalCode)?.ToUpperInvariant();
        var validation = ValidateProduct(requestedInternalCode, request.Name, request.Description, request.Barcode,
            request.BarcodeFormat, request.GenerateBarcode, request.RetailPrice, request.WholesalePrice,
            request.TaxPercentage, request.MinimumStock, allowGeneratedBarcodeWithoutValue: true,
            allowMissingInternalCode: true, allowWithoutPrice: request.ForPurchaseOrder);
        if (validation is not null) return Result.Failure<ProductDto>(validation);
        var related = await ValidateRelationsAsync(request.CategoryId, request.MeasurementUnitId, request.SupplierId, cancellationToken);
        if (related.Error is not null) return Result.Failure<ProductDto>(related.Error);
        if (string.IsNullOrWhiteSpace(related.Category!.Abreviatura))
            return Result.Failure<ProductDto>(ApplicationError.Validation("Configure la abreviatura de la categoría antes de crear productos."));

        if (requestedInternalCode is not null &&
            await repository.ProductInternalCodeExistsAsync(requestedInternalCode, null, cancellationToken))
            return Result.Failure<ProductDto>(ApplicationError.Conflict("Ya existe un producto con ese código interno."));
        var internalCode = await repository.AllocateProductReferenceAsync(request.CategoryId, cancellationToken);
        var barcode = request.GenerateBarcode ? ProductCode.GenerateOwnedBarcode(internalCode) : NormalizeOptional(request.Barcode);
        if (barcode is not null && await repository.ProductBarcodeExistsAsync(barcode, null, cancellationToken))
            return Result.Failure<ProductDto>(ApplicationError.Conflict("El código ya identifica otro producto."));
        var format = request.GenerateBarcode ? "CODE128" : NormalizeOptional(request.BarcodeFormat)?.ToUpperInvariant();
        var productId = Guid.CreateVersion7();

        var product = Producto.Create(request.CategoryId, request.MeasurementUnitId, request.SupplierId,
            internalCode, barcode, format, request.GenerateBarcode, request.Name.Trim(), request.Description,
            request.RetailPrice, request.WholesalePrice, request.TaxPercentage, request.MinimumStock,
            actor.UserId, clock.UtcNow, productId);
        product.Categoria = related.Category!;
        product.UnidadMedida = related.Unit!;
        MovimientoInventario? movement = null;
        var correlationId = Guid.CreateVersion7();
        if (request.InitialQuantity > 0)
        {
            product.StockActual = request.InitialQuantity;
            product.CostoPromedio = request.InitialUnitCost;
            movement = new MovimientoInventario
            {
                Id = Guid.CreateVersion7(), ProductoId = product.Id, Producto = product,
                UsuarioId = actor.UserId, TipoMovimiento = "INVENTARIO_INICIAL",
                CantidadStock = request.InitialQuantity, CantidadReservada = 0,
                StockAnterior = 0, StockPosterior = request.InitialQuantity,
                ReservadoAnterior = 0, ReservadoPosterior = 0,
                CostoPromedioAnterior = null, CostoPromedioPosterior = request.InitialUnitCost,
                FechaHora = clock.UtcNow.UtcDateTime, CorrelacionId = correlationId
            };
            await repository.AddMovementAsync(movement, cancellationToken);
        }
        await repository.AddProductAsync(product, cancellationToken);
        await AuditWriter.WriteAsync(auditRepository, clock, actor.UserId, AuditAction.ProductCreated,
            nameof(Producto), product.Id, new { product.CodigoInterno, product.Nombre, product.CategoriaId,
                InitialQuantity = request.InitialQuantity, MovementId = movement?.Id },
            cancellationToken, correlationId, terminal?.Id);
        var canSeeCost = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.ProductCostsRead, cancellationToken);
        if (key is not null)
        {
            var operation = new OperacionIdempotente
            {
                Id = Guid.CreateVersion7(), InstalacionId = installation!.Id, TerminalId = terminal!.Id,
                UsuarioId = actor.UserId, ClaveIdempotencia = key, TipoOperacion = "CREAR_PRODUCTO",
                HashSolicitud = requestHash!, Entidad = nameof(Producto), EntidadId = product.Id,
                CorrelacionId = correlationId, FechaRegistro = clock.UtcNow.UtcDateTime,
                Resultado = JsonSerializer.Serialize(Map(product, canSeeCost))
            };
            await repository.AddIdempotencyAsync(operation, cancellationToken);
        }
        await unitOfWork.SaveChangesAsync(cancellationToken);
        if (requestedInternalCode is not null)
            await repository.AddProductCodeAliasAsync(product.Id, requestedInternalCode, cancellationToken);
        var response = Map(product, canSeeCost);
        await transaction.CommitAsync(cancellationToken);
        return Result.Success(response);
    }

    public async Task<Result<ProductDto>> UpdateProductAsync(
        ActorContext actor, Guid productId, UpdateProductRequest request, CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(request);
        if (await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.ProductsSensitiveUpdate, cancellationToken))
        {
            if (request.Authorization is not null)
                return Result.Failure<ProductDto>(ApplicationError.Validation("Quien edita productos con su propio permiso no envía autorización."));
            return await UpdateProductCoreAsync(actor, productId, request, false, cancellationToken);
        }

        // Decisión D5 del 23/11/2026: el Supervisor (crea productos) cambia precio y datos con la autorización del Administrador.
        var error = await RequireAsync(actor, PermissionCodes.ProductsCreate, cancellationToken);
        if (error is not null) return Result.Failure<ProductDto>(error);
        if (request.Authorization is null)
            return Result.Failure<ProductDto>(ApplicationError.Forbidden(
                "Para cambiar el precio o los datos de un producto, un Supervisor necesita la autorización del Administrador (carné o usuario y contraseña)."));
        if (request.Authorization.UsesCredential())
        {
            if (request.Authorization.MixesCredentialWithPassword())
                return Result.Failure<ProductDto>(ApplicationError.Validation("Envíe el carné escaneado o usuario y contraseña, no ambos."));
            var (scannedUserName, scannedCredentialId) = await credentialResolver.ResolveOrUnknownAsync(request.Authorization.CredentialToken!, cancellationToken);
            request = request with { Authorization = request.Authorization with { UserName = scannedUserName, ResolvedCredentialId = scannedCredentialId } };
        }
        if (!request.Authorization!.IsComplete())
            return Result.Failure<ProductDto>(ApplicationError.Validation("Indique usuario y contraseña del Administrador o escanee su carné."));
        var account = request.Authorization.UserName!.Trim().ToUpperInvariant();
        return await loginAttemptCoordinator.ExecuteAsync(account,
            token => UpdateProductCoreAsync(actor, productId, request, true, token), cancellationToken);
    }

    private async Task<Result<ProductDto>> UpdateProductCoreAsync(
        ActorContext actor, Guid productId, UpdateProductRequest request, bool needsAuthorization, CancellationToken cancellationToken)
    {
        var validation = ValidateProduct(request.InternalCode, request.Name, request.Description, request.Barcode,
            request.BarcodeFormat, request.BarcodeGenerated, request.RetailPrice, request.WholesalePrice,
            request.TaxPercentage, request.MinimumStock, allowGeneratedBarcodeWithoutValue: false);
        if (validation is not null) return Result.Failure<ProductDto>(validation);
        var product = await repository.GetProductAsync(productId, cancellationToken);
        if (product is null) return Result.Failure<ProductDto>(ApplicationError.NotFound("el producto"));
        if (product.Version != request.Version) return Result.Failure<ProductDto>(VersionConflict);
        if (!string.Equals(product.CodigoInterno, request.InternalCode.Trim(), StringComparison.Ordinal))
            return Result.Failure<ProductDto>(ApplicationError.Validation("El N.º de producto es permanente y no puede cambiarse."));
        if (request.BarcodeGenerated != product.CodigoBarrasGenerado ||
            (product.CodigoBarrasGenerado && (request.Barcode != product.CodigoBarras || request.BarcodeFormat != product.FormatoCodigoBarras)))
            return Result.Failure<ProductDto>(ApplicationError.Validation("La edición debe conservar el código generado y sus metadatos."));
        var related = await ValidateRelationsAsync(request.CategoryId, request.MeasurementUnitId, request.SupplierId, cancellationToken);
        if (related.Error is not null) return Result.Failure<ProductDto>(related.Error);
        var internalCode = request.InternalCode.Trim().ToUpperInvariant();
        var barcode = NormalizeOptional(request.Barcode);
        if (await repository.ProductInternalCodeExistsAsync(internalCode, product.Id, cancellationToken))
            return Result.Failure<ProductDto>(ApplicationError.Conflict("Ya existe un producto con ese código interno."));
        if (barcode is not null && await repository.ProductBarcodeExistsAsync(barcode, product.Id, cancellationToken))
            return Result.Failure<ProductDto>(ApplicationError.Conflict("Ya existe un producto con ese código de barras."));

        Usuario? authorizer = null;
        if (needsAuthorization)
        {
            var validated = await AuthorizerValidator.ValidateAsync(userRepository, passwordHasher, permissionChecker,
                auditRepository, clock, actor, request.Authorization, PermissionCodes.ProductsSensitiveUpdate,
                RoleLevel.Administrador, ApplicationError.Forbidden(
                    "Solo un Administrador activo autoriza el cambio de un producto. Revise el usuario y la contraseña o escanee su carné."),
                cancellationToken);
            if (validated.IsFailure)
            {
                await AuditWriter.WriteAsync(auditRepository, clock, actor.UserId, AuditAction.ProductUpdated, nameof(Producto),
                    product.Id, new { Failure = "INVALID_AUTHORIZER_CREDENTIALS_OR_PERMISSION", product.CodigoInterno }, cancellationToken);
                await unitOfWork.SaveChangesAsync(cancellationToken);
                return Result.Failure<ProductDto>(validated.Error!);
            }
            authorizer = validated.Value;
        }

        var previousRetailPrice = product.PrecioMinorista;
        var previousWholesalePrice = product.PrecioMayorista;
        product.Update(request.CategoryId, request.MeasurementUnitId, request.SupplierId, internalCode,
            barcode, NormalizeOptional(request.BarcodeFormat)?.ToUpperInvariant(), request.BarcodeGenerated,
            request.Name.Trim(), request.Description, request.RetailPrice, request.WholesalePrice,
            request.TaxPercentage, request.MinimumStock, actor.UserId, clock.UtcNow);
        product.Categoria = related.Category!;
        product.UnidadMedida = related.Unit!;
        await AuditWriter.WriteAsync(auditRepository, clock, actor.UserId, AuditAction.ProductUpdated,
            nameof(Producto), product.Id, new
            {
                product.CodigoInterno, product.Nombre, product.PrecioMinorista, product.Version,
                PreviousRetailPrice = previousRetailPrice == product.PrecioMinorista ? (decimal?)null : previousRetailPrice,
                PreviousWholesalePrice = previousWholesalePrice == product.PrecioMayorista ? null : previousWholesalePrice,
                AuthorizedBy = authorizer?.UserName,
                AuthorizedWith = authorizer is null ? null : request.Authorization!.UsesCredential() ? "CARNE" : "CONTRASENA"
            }, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        var canViewCost = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.ProductCostsRead, cancellationToken);
        return Result.Success(Map(product, canViewCost));
    }

    public async Task<Result> DeleteProductAsync(ActorContext actor, Guid productId, long expectedVersion,
        CancellationToken cancellationToken = default)
    {
        var authorization = await userRepository.GetAuthorizationSnapshotAsync(actor.UserId, cancellationToken);
        if (authorization is null || !authorization.Roles.Any(role => role.Code == RoleCodes.Administrator) ||
            !await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.ProductsSensitiveUpdate, cancellationToken))
            return Result.Failure(ApplicationError.Forbidden());
        if (expectedVersion < 1)
            return Result.Failure(ApplicationError.Validation("expectedVersion debe ser positivo."));

        await using var transaction = await repository.BeginTransactionAsync(cancellationToken);
        var product = await repository.GetProductForUpdateAsync(productId, cancellationToken);
        if (product is null) return Result.Failure(ApplicationError.NotFound("el producto"));
        if (product.Version != expectedVersion) return Result.Failure(VersionConflict);
        if (await repository.HasProductHistoryAsync(productId, cancellationToken))
            return Result.Failure(ApplicationError.Conflict("El producto tiene historial comercial; solo puede inactivarse."));

        await repository.DeleteProductOwnedDataAsync(productId, cancellationToken);
        await AuditWriter.WriteAsync(auditRepository, clock, actor.UserId, AuditAction.ProductDeleted,
            nameof(Producto), productId, new { Id = productId, Codigo = product.CodigoInterno,
                Nombre = product.Nombre, UsuarioId = actor.UserId }, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return Result.Success();
    }

    public async Task<Result<ProductDto>> SetProductActiveAsync(
        ActorContext actor, Guid productId, bool active, CancellationToken cancellationToken = default)
    {
        var error = await RequireAsync(actor, PermissionCodes.ProductsSensitiveUpdate, cancellationToken);
        if (error is not null) return Result.Failure<ProductDto>(error);
        var product = await repository.GetProductAsync(productId, cancellationToken);
        if (product is null) return Result.Failure<ProductDto>(ApplicationError.NotFound("el producto"));
        if (active && (!product.Categoria.Activo || !product.UnidadMedida.Activo))
            return Result.Failure<ProductDto>(ApplicationError.Validation(
                "La categoría y la unidad de medida deben estar activas para reactivar el producto."));
        if (active) product.Activate(actor.UserId, clock.UtcNow);
        else product.Deactivate(actor.UserId, clock.UtcNow);
        await AuditWriter.WriteAsync(auditRepository, clock, actor.UserId,
            active ? AuditAction.ProductActivated : AuditAction.ProductDeactivated,
            nameof(Producto), product.Id, new { product.CodigoInterno }, cancellationToken);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        var canViewCost = await permissionChecker.HasPermissionAsync(actor.UserId, PermissionCodes.ProductCostsRead, cancellationToken);
        return Result.Success(Map(product, canViewCost));
    }

    private async Task<ApplicationError?> RequireAsync(ActorContext actor, string permission, CancellationToken cancellationToken) =>
        await permissionChecker.HasPermissionAsync(actor.UserId, permission, cancellationToken)
            ? null : ApplicationError.Forbidden();

    private async Task<(Categoria? Category, UnidadMedida? Unit, ApplicationError? Error)> ValidateRelationsAsync(
        Guid categoryId, Guid unitId, Guid? supplierId, CancellationToken cancellationToken)
    {
        var category = await repository.GetCategoryAsync(categoryId, cancellationToken);
        if (category is null || !category.Activo) return (null, null, ApplicationError.Validation("La categoría debe existir y estar activa."));
        var unit = await repository.GetMeasurementUnitAsync(unitId, cancellationToken);
        if (unit is null || !unit.Activo) return (null, null, ApplicationError.Validation("La unidad de medida debe existir y estar activa."));
        if (supplierId is Guid id && !await repository.ActiveSupplierExistsAsync(id, cancellationToken))
            return (null, null, ApplicationError.Validation("El proveedor debe existir y estar activo."));
        return (category, unit, null);
    }

    private static ApplicationError? ValidateCategory(string? name, string? description)
    {
        if (string.IsNullOrWhiteSpace(name)) return ApplicationError.Validation("El nombre de la categoría es obligatorio.");
        if (name.Trim().Length > 100) return ApplicationError.Validation("El nombre de la categoría no puede superar 100 caracteres.");
        if (description?.Trim().Length > 500) return ApplicationError.Validation("La descripción de la categoría no puede superar 500 caracteres.");
        return null;
    }

    private static bool InvalidAbbreviation(string? value)
    {
        var normalized = value?.Trim().ToUpperInvariant();
        return normalized is null || normalized.Length is < 2 or > 10 ||
            normalized.Any(c => c is < 'A' or > 'Z');
    }

    private static ApplicationError? ValidateProduct(
        string? internalCode, string? name, string? description, string? barcode, string? barcodeFormat,
        bool barcodeGenerated, decimal retailPrice, decimal? wholesalePrice, decimal? taxPercentage, int minimumStock,
        bool allowGeneratedBarcodeWithoutValue, bool allowMissingInternalCode = false, bool allowWithoutPrice = false)
    {
        if ((!allowMissingInternalCode && string.IsNullOrWhiteSpace(internalCode)) || internalCode?.Trim().Length > 50)
            return ApplicationError.Validation("El código interno es obligatorio y no puede superar 50 caracteres.");
        if (string.IsNullOrWhiteSpace(name) || name.Trim().Length > 200)
            return ApplicationError.Validation("El nombre es obligatorio y no puede superar 200 caracteres.");
        if (!ProductPricePolicy.IsValidRetailPrice(retailPrice, allowWithoutPrice))
            return ApplicationError.Validation("El precio de venta debe ser un valor entero de al menos $100.");
        if (wholesalePrice is decimal value && !ProductPricePolicy.IsValid(value))
            return ApplicationError.Validation("El precio mayorista debe quedar vacío o ser un valor entero de al menos $100.");
        if (taxPercentage is < 0 or > 100) return ApplicationError.Validation("El IVA debe estar entre 0 y 100.");
        if (minimumStock < 0) return ApplicationError.Validation("El stock mínimo no puede ser negativo.");
        var normalizedBarcode = NormalizeOptional(barcode);
        var normalizedFormat = NormalizeOptional(barcodeFormat)?.ToUpperInvariant();
        if (barcodeGenerated && normalizedBarcode is null && !allowGeneratedBarcodeWithoutValue)
            return ApplicationError.Validation("Un código de barras marcado como generado requiere el código y un formato válido.");
        if (!(allowGeneratedBarcodeWithoutValue && barcodeGenerated && normalizedBarcode is null))
        {
            if (normalizedBarcode?.Length > 100) return ApplicationError.Validation("El código de barras no puede superar 100 caracteres.");
            if (normalizedBarcode is null && normalizedFormat is not null ||
                barcodeGenerated && normalizedBarcode is not null && normalizedFormat is null)
                return ApplicationError.Validation("Un código generado requiere formato; un código externo puede tener formato desconocido.");
            if (normalizedFormat is not null && !BarcodeFormats.Contains(normalizedFormat))
                return ApplicationError.Validation("El formato de código de barras no es válido.");
        }
        return null;
    }

    private static ApplicationError? ValidatePaging(int page, int pageSize) =>
        page < 1 || pageSize is < 1 or > 200
            ? ApplicationError.Validation("La página debe ser mayor que cero y el tamaño debe estar entre 1 y 200.")
            : null;

    private static string? NormalizeOptional(string? value) => string.IsNullOrWhiteSpace(value) ? null : value.Trim();
    private static CategoryDto Map(Categoria x) => new(x.Id, x.Nombre, x.Descripcion, x.Activo, x.Version, x.Abreviatura);
    private static MeasurementUnitDto Map(UnidadMedida x) => new(x.Id, x.Codigo, x.Nombre, x.Simbolo, x.Activo);
    private static ProductDto Map(Producto x, bool canViewCost) => new(
        x.Id, x.CategoriaId, x.Categoria.Nombre, x.UnidadMedidaId, x.UnidadMedida.Codigo, x.ProveedorId,
        x.CodigoInterno, x.CodigoBarras, x.FormatoCodigoBarras, x.CodigoBarrasGenerado, x.Nombre, x.Descripcion,
        x.PrecioMinorista, x.PrecioMayorista, canViewCost ? x.CostoPromedio : null, canViewCost,
        x.PorcentajeIva, x.StockActual, x.StockReservado, x.StockDisponible, x.StockMinimo, x.Agotado, x.Activo, x.Version);
    private static PurchaseCostHistoryItemDto Map(DetalleCompra x) => new(
        x.CompraId,
        x.Compra.FechaDocumento,
        x.Compra.FechaHoraConfirmacion!.Value,
        x.Compra.Estado,
        x.Compra.ProveedorId,
        x.Compra.NumeroDocumentoProveedor,
        x.Cantidad,
        x.CostoUnitarioDocumento,
        x.CostoPromedioAnterior,
        x.CostoPromedioResultante,
        x.PrecioVentaAnterior,
        x.PrecioVentaNuevo);

    private static readonly ApplicationError VersionConflict =
        ApplicationError.ConcurrencyConflict("El registro fue modificado por otro usuario. Recargue los datos e intente nuevamente.");
}
